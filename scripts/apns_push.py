#!/usr/bin/env python3
"""Cydeck release notifications. Use --dry-run to inspect eligible counts without credentials."""
import argparse
import asyncio
import base64
import hashlib
import json
import logging
import os
import re
import secrets
import sqlite3
import subprocess
import sys
import time
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_feed import system, version

TEAM = "HY47J4787Q"
TOPIC = "com.oozoofrog.cydeck"
TOKEN = re.compile("(?:[0-9a-f]{2}){32,100}")
PAGE_SIZE = 10
LIMIT = 100_000


def hourly_limit(name, default):
    try:
        value = int(os.getenv(name, str(default)))
        if value >= 1:
            return value
    except ValueError:
        pass
    logging.warning("Invalid %s. Using %d.", name, default)
    return default


class AdmissionLimits:
    def __init__(self):
        self.per_client = hourly_limit("CYDECK_APNS_MAX_NEW_PER_IP_PER_HOUR", 10)
        self.total = hourly_limit("CYDECK_APNS_MAX_NEW_PER_HOUR", 2000)


def database():
    path = Path(os.getenv("CYDECK_APNS_DB", Path(__file__).with_name("devices.sqlite3")))
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)
    db = sqlite3.connect(path, timeout=1)
    # Serialize upgrades with the standalone sender and retain pre-upgrade receipts.
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("""CREATE TABLE IF NOT EXISTS devices(
            token TEXT PRIMARY KEY, environment TEXT NOT NULL, app TEXT NOT NULL,
            os TEXT NOT NULL, revision INTEGER NOT NULL, notified TEXT,
            proven INTEGER NOT NULL DEFAULT 0)""")
        if "proven" not in {row[1] for row in db.execute("PRAGMA table_info(devices)")}:
            db.execute("ALTER TABLE devices ADD COLUMN proven INTEGER NOT NULL DEFAULT 0")
            db.execute("UPDATE devices SET proven=1 WHERE notified IS NOT NULL")
        db.execute("CREATE TABLE IF NOT EXISTS admissions (created REAL NOT NULL, client BLOB)")
        if "client" not in {row[1] for row in db.execute("PRAGMA table_info(admissions)")}:
            db.execute("ALTER TABLE admissions ADD COLUMN client BLOB")
    return db


def update(db, fields, remove, client, limits):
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
            # Count new inserts even after unregister, pruning or a server restart.
            now = time.time()
            db.execute("DELETE FROM admissions WHERE created <= ?", (now - 3600,))
            # Keep the quota ledger separate from device records and omit raw addresses.
            bucket = hashlib.sha256(client.encode("ascii")).digest()
            used = db.execute("SELECT count(*) FROM admissions WHERE client=?", (bucket,)).fetchone()[0]
            if used >= limits.per_client:
                return 429
            if db.execute("SELECT count(*) FROM admissions").fetchone()[0] >= limits.total:
                return 429
            db.execute("INSERT INTO admissions(created,client) VALUES (?,?)", (now, bucket))
        db.execute("""INSERT INTO devices(token,environment,app,os,revision) VALUES(?,?,?,?,?)
            ON CONFLICT(token) DO UPDATE SET environment=excluded.environment,
                app=excluded.app, os=excluded.os, revision=excluded.revision""",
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


def response(data, status, exit_code):
    if exit_code:
        return 0, "CurlError"
    if not data:
        return status, None
    try:
        obj = json.loads(data)
        if isinstance(obj, dict) and isinstance(obj.get("reason"), str):
            return status, obj["reason"]
    except (ValueError, RecursionError):
        pass
    return status if status >= 400 else 0, "MalformedResponse"


async def transport(urls, headers, payload, *, loopback=False):
    """One sequential curl handle pool per environment. Credentials stay on stdin."""
    marker = secrets.token_hex(16)
    proto = "=http" if loopback else "=https"
    options = ["http2", 'noproxy = "*"', f'proto = "{proto}"', "max-time = 15", "max-filesize = 4096",
               *(f'header = "{k}: {v}"' for k, v in headers.items()),
               "data-binary = " + json.dumps(payload.decode("ascii"))]
    transfers = []
    for index, url in enumerate(urls):
        if loopback and not re.fullmatch(r"http://127\.0\.0\.1:[0-9]+/[a-z0-9/]*", url):
            raise ValueError("Expected loopback")
        end = f"{marker}:{index}:%{{http_code}}:%{{exitcode}}"
        transfers.append("\n".join(options + ["url = " + json.dumps(url), f'write-out = "{end}\\n"']))
    proc = await asyncio.create_subprocess_exec(
        "/usr/bin/curl", "-q", "--silent", "--http2", "--noproxy", "*", "--proto", proto,
        "-K", "-", stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
    output, _ = await proc.communicate(("\nnext\n".join(transfers) + "\n").encode("ascii"))
    # curl's process exit describes the last transfer. Trust only complete indexed records.
    results = [(0, "CurlError")] * len(urls)
    start = 0
    for match in re.finditer(marker.encode() + rb":(\d+):(\d{3}):(\d+)\n", output):
        index, status, code = map(int, match.groups())
        if index < len(results):
            results[index] = response(output[start:match.start()], status, code)
        start = match.end()
    return results


# Log only fixed categories. Never emit arbitrary provider text or exception details.
REASONS = frozenset("""
    BadDeviceToken DeviceTokenNotForTopic Unregistered InvalidProviderToken ExpiredProviderToken
    MissingProviderToken TooManyProviderTokenUpdates BadTopic TopicDisallowed MissingTopic BadPriority
    BadExpirationDate BadCollapseId BadCertificate BadCertificateEnvironment BadPath PayloadTooLarge
    Forbidden TooManyRequests InternalServerError ServiceUnavailable Shutdown IdleTimeout
    CurlError MalformedResponse TransportError SigningError
""".split())


class Sender:
    def __init__(self, db, provider, send=transport, pause=asyncio.sleep):
        self.pause = pause
        self.db, self.provider, self.send = db, provider, send

    @classmethod
    def configured(cls, db):
        path, key_id = os.getenv("CYDECK_APNS_KEY_PATH"), os.getenv("CYDECK_APNS_KEY_ID")
        if path and key_id and Path(path).is_file() and re.fullmatch("[A-Z0-9]{10}", key_id):
            return cls(db, Provider(path, key_id))
        logging.warning("APNs disabled. Set CYDECK_APNS_KEY_PATH and CYDECK_APNS_KEY_ID.")
        return None

    async def submit(self, env, batch, release, payload):
        host = "api.push.apple.com" if env == "production" else "api.sandbox.push.apple.com"
        try:
            jwt = self.provider.jwt(int(time.time()))
        except (OSError, ValueError, subprocess.SubprocessError):
            return [(0, "SigningError")] * len(batch)
        headers = {"authorization": "bearer " + jwt, "apns-topic": TOPIC, "apns-push-type": "background",
                   "apns-priority": "5", "apns-expiration": str(int(time.time()) + 86400),
                   "apns-collapse-id": "cydeck-update-" + release, "content-type": "application/json"}
        urls = [f"https://{host}/3/device/{token}" for token, _ in batch]
        try:
            replies = await self.send(urls, headers, payload)
            if len(replies) != len(batch):
                raise ValueError("Incomplete batch")
            return replies
        except (OSError, ValueError, subprocess.SubprocessError):
            return [(0, "TransportError")] * len(batch)

    def record(self, row, release, status, reason):
        with self.db:
            if status == 410 or (status == 400 and reason in ("BadDeviceToken", "DeviceTokenNotForTopic")):
                self.db.execute("DELETE FROM devices WHERE token=? AND revision=?", row)
            elif status == 200:
                self.db.execute("UPDATE devices SET notified=?, proven=1 WHERE token=? AND revision=?", (release, *row))
            else:
                return False
        return True

    def pages(self, release):
        # Finish proven installs before any unproven batch can trip the breaker.
        for proven in (1, 0):
            cursor = ""
            while True:
                # No open cursor or transaction across network I/O.
                rows = self.db.execute("""SELECT token,environment,app,os,revision FROM devices
                    WHERE proven=? AND token>? AND notified IS NOT ? ORDER BY token LIMIT ?""",
                    (proven, cursor, release, PAGE_SIZE)).fetchall()
                if not rows:
                    break
                cursor = rows[-1][0]
                yield proven, rows

    async def dispatch(self, release, minimum, dry_run=False):
        target = version("v" + release)
        required = system(minimum) if minimum is not None else (0, 0, 0)
        hint = {"version": release}
        if minimum is not None:
            hint["minimum_system_version"] = minimum
        payload = compact({"aps": {"content-available": 1}, "cydeck": hint})
        count = failures = completed = bad_tokens = 0
        outcomes = Counter()
        for proven, rows in self.pages(release):
            groups = {}
            for token, env, app, os_version, revision in rows:
                if env != "production" and not (env == "sandbox" and os.getenv("CYDECK_APNS_ALLOW_SANDBOX") == "1"):
                    continue
                try:
                    if TOKEN.fullmatch(token) and system(os_version) >= required and version("v" + app) < target:
                        groups.setdefault(env, []).append((token, revision))
                        count += 1
                except (ValueError, TypeError):
                    outcomes[0, "InvalidRow"] += 1
                    failures += 1
            if dry_run:
                continue
            for env, batch in groups.items():
                for attempt in range(2):
                    replies = await self.submit(env, batch, release, payload)
                    retry = []
                    for row, (status, reason) in zip(batch, replies):
                        category = reason if reason in REASONS else ("Other" if reason else "None")
                        outcomes[status, category] += 1
                        if not proven and status > 0:
                            completed += 1
                            bad_tokens += status == 400 and reason == "BadDeviceToken"
                        if attempt == 0 and (status == 429 or 500 <= status < 600):
                            retry.append(row)
                            continue
                        try:
                            if not self.record(row, release, status, reason):
                                failures += 1
                        except sqlite3.Error:
                            outcomes[0, "DatabaseError"] += 1
                            failures += 1
                    if not proven and completed >= 20 and bad_tokens * 2 >= completed:
                        logging.warning("APNs stopped unproven phase: BadDeviceToken=%d completed=%d outcomes=%s",
                                        bad_tokens, completed, dict(outcomes))
                        return failures + len(retry) + 1
                    if not retry:
                        break
                    await self.pause(1)
                    # A user may opt out or rotate the token during the retry delay.
                    batch = []
                    for row in retry:
                        try:
                            if self.db.execute("SELECT 1 FROM devices WHERE token=? AND revision=?", row).fetchone():
                                batch.append(row)
                        except sqlite3.Error:
                            outcomes[0, "DatabaseError"] += 1
                            failures += 1
                    if not batch:
                        break
            await asyncio.sleep(0)
        logging.info("APNs %s eligible=%d failed=%d dry_run=%s outcomes=%s", release, count, failures,
                     dry_run, dict(outcomes))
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
