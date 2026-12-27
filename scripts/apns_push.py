#!/usr/bin/env python3
"""Cydeck release notifications. Use --dry-run to inspect eligible counts without credentials."""
import argparse
import asyncio
import base64
import json
import logging
import os
import re
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_feed import system, version

TEAM = "HY47J4787Q"
TOPIC = "com.oozoofrog.cydeck"
TOKEN = re.compile("[0-9a-f]{64,200}")
LIMIT = 100_000


def database():
    path = Path(os.getenv("CYDECK_APNS_DB", Path(__file__).with_name("devices.sqlite3")))
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)
    db = sqlite3.connect(path, timeout=1)
    db.execute("""CREATE TABLE IF NOT EXISTS devices(
        token TEXT PRIMARY KEY, environment TEXT NOT NULL, app TEXT NOT NULL,
        os TEXT NOT NULL, revision INTEGER NOT NULL, notified TEXT)""")
    return db


def update(db, fields, remove):
    if not isinstance(fields, dict) or not all(isinstance(v, str) for v in fields.values()):
        raise ValueError()
    token = fields.get("token", "")
    if not TOKEN.fullmatch(token):
        raise ValueError()
    if remove:
        if set(fields) != {"token"}:
            raise ValueError()
        with db:
            db.execute("DELETE FROM devices WHERE token=?", (token,))
        return 200
    if set(fields) != {"token", "environment", "appVersion", "osVersion"}:
        raise ValueError()
    env, app, os_version = fields["environment"], fields["appVersion"], fields["osVersion"]
    if env != "production" and not (env == "sandbox" and os.getenv("CYDECK_APNS_ALLOW_SANDBOX") == "1"):
        raise ValueError()
    version("v" + app)
    system(os_version)
    with db:
        db.execute("BEGIN IMMEDIATE")
        if not db.execute("SELECT 1 FROM devices WHERE token=?", (token,)).fetchone():
            if db.execute("SELECT count(*) FROM devices").fetchone()[0] >= LIMIT:
                return 503
        db.execute("INSERT OR REPLACE INTO devices VALUES(?,?,?,?,?,NULL)",
                   (token, env, app, os_version, time.time_ns()))
    return 200


def raw_signature(der):
    """Decode the two positive, minimally encoded P-256 INTEGERs in an ECDSA signature."""
    if not 8 <= len(der) <= 72 or der[:2] != bytes([0x30, len(der)-2]):
        raise ValueError("Invalid signature sequence")
    rest, result = der[2:], b""
    for _ in range(2):
        if len(rest) < 3 or rest[0] != 2 or not 1 <= rest[1] <= min(33, len(rest)-2):
            raise ValueError("Invalid signature length")
        n = rest[1]
        value, rest = rest[2:2+n], rest[2+n:]
        if value[0] & 128 or (value[0] == 0 and (n == 1 or value[1] < 128)):
            raise ValueError("Invalid signature integer")
        value = value.lstrip(b"\0")
        if len(value) > 32:
            raise ValueError("Oversized signature integer")
        result += value.rjust(32, b"\0")
    if rest:
        raise ValueError("Trailing signature data")
    return result


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def compact(obj):
    return json.dumps(obj, separators=(",", ":")).encode("ascii")


class Provider:
    def __init__(self, path, key_id):
        if not re.fullmatch("[A-Z0-9]{10}", key_id):
            raise ValueError("Invalid key ID")
        self.path, self.key_id = path, key_id
        self.cached = None
        self.issued = 0

    def jwt(self, now):
        if self.cached and 0 <= now - self.issued < 49 * 60:
            return self.cached
        header = b64(compact({"alg": "ES256", "kid": self.key_id}))
        claims = b64(compact({"iss": TEAM, "iat": now}))
        body = header + "." + claims
        sig = subprocess.run(["/usr/bin/openssl", "dgst", "-sha256", "-sign", self.path],
                             input=body.encode("ascii"), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             check=True, timeout=5).stdout
        self.cached = body + "." + b64(raw_signature(sig))
        self.issued = now
        return self.cached


async def transport(url, headers, payload):
    # Keep the token, JWT and payload out of process arguments and diagnostics.
    config = [f'url = "{url}"', *(f'header = "{k}: {v}"' for k, v in headers.items()),
              "data-binary = " + json.dumps(payload.decode("ascii"))]
    proc = await asyncio.create_subprocess_exec(
        "/usr/bin/curl", "-q", "--http2", "--silent", "--max-time", "15", "--max-filesize", "4096",
        "--write-out", "\\n%{http_code}", "--config", "-", stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
    body, _ = await proc.communicate(("\n".join(config) + "\n").encode("ascii"))
    if proc.returncode:
        raise OSError("APNs transport failed")
    data, status = body.rsplit(b"\n", 1)
    return int(status), json.loads(data).get("reason") if data else None


class Sender:
    def __init__(self, db, provider, send=transport):
        self.db, self.provider, self.send = db, provider, send

    @classmethod
    def configured(cls, db):
        path, key_id = os.getenv("CYDECK_APNS_KEY_PATH"), os.getenv("CYDECK_APNS_KEY_ID")
        if path and key_id and Path(path).is_file() and re.fullmatch("[A-Z0-9]{10}", key_id):
            return cls(db, Provider(path, key_id))
        logging.warning("APNs disabled. Set CYDECK_APNS_KEY_PATH and CYDECK_APNS_KEY_ID.")
        return None

    async def dispatch(self, release, minimum, dry_run=False):
        target = version("v" + release)
        required = system(minimum) if minimum is not None else (0, 0, 0)
        hint = {"version": release}
        if minimum is not None:
            hint["minimum_system_version"] = minimum
        payload = compact({"aps": {"content-available": 1}, "cydeck": hint})
        count = failures = 0

        async def deliver(token, env, revision, jwt):
            host = "api.push.apple.com" if env == "production" else "api.sandbox.push.apple.com"
            headers = {"authorization": "bearer " + jwt, "apns-topic": TOPIC, "apns-push-type": "background",
                       "apns-priority": "5", "apns-expiration": str(int(time.time()) + 86400),
                       "apns-collapse-id": "cydeck-update-" + release, "content-type": "application/json"}
            try:
                status, reason = await self.send(f"https://{host}/3/device/{token}", headers, payload)
            except (OSError, ValueError):
                return False
            with self.db:
                if status == 410 or (status == 400 and reason == "BadDeviceToken"):
                    self.db.execute("DELETE FROM devices WHERE token=? AND revision=?", (token, revision))
                elif status == 200:
                    self.db.execute("UPDATE devices SET notified=? WHERE token=? AND revision=?",
                                    (release, token, revision))
                else:
                    return False
            return True

        # Do not hold a read cursor or transaction across network I/O.
        cursor = ""
        while True:
            rows = self.db.execute("""SELECT token,environment,app,os,revision FROM devices
                WHERE token>? AND notified IS NOT ? ORDER BY token LIMIT 8""", (cursor, release)).fetchall()
            if not rows:
                break
            cursor = rows[-1][0]
            batch = []
            for token, env, app, os_version, revision in rows:
                if env != "production" and not (env == "sandbox" and os.getenv("CYDECK_APNS_ALLOW_SANDBOX") == "1"):
                    continue
                if TOKEN.fullmatch(token) and system(os_version) >= required and version("v" + app) < target:
                    batch.append((token, env, revision))
            count += len(batch)
            if batch and not dry_run:
                jwt = self.provider.jwt(int(time.time()))
                failures += (await asyncio.gather(*(deliver(*row, jwt) for row in batch))).count(False)
            await asyncio.sleep(0)
        logging.info("APNs %s eligible=%d failed=%d dry_run=%s", release, count, failures, dry_run)
        return failures


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--minimum-system-version")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    db = database()
    try:
        sender = Sender(db, None) if args.dry_run else Sender.configured(db)
        if sender is None:
            raise SystemExit(1)
        if asyncio.run(sender.dispatch(args.version, args.minimum_system_version, args.dry_run)):
            raise SystemExit(1)
    finally:
        db.close()
