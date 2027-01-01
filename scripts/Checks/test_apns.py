import asyncio
import base64
import importlib.util
import json
import logging
import os
from pathlib import Path
import stat
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import Mock, patch

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import apns_push as apns

spec = importlib.util.spec_from_file_location("server", SCRIPTS / "release-server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)
# On a busy Mac asyncio's slow-callback warnings land in assertLogs before the line under test.
logging.getLogger("asyncio").propagate = False
TOKEN = "ab" * 32
BODY = dict(token=TOKEN, environment="production", appVersion="1.21.1", osVersion="26.0.1")


class RegistrationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.path = Path(root.name) / "test.db"
        env = patch.dict(os.environ, {"CYDECK_APNS_DB": str(self.path)}, clear=True)
        env.start()
        self.addCleanup(env.stop)
        self.db = apns.database()
        self.addCleanup(self.db.close)
        self.server = server.Releases(self.db)
        self.listener = await asyncio.start_server(self.server.client, "127.0.0.1", 0)
        self.port = self.listener.sockets[0].getsockname()[1]

    async def asyncTearDown(self):
        self.listener.close()
        await self.listener.wait_closed()

    async def post(self, fields=BODY, route="register", length=None, mime="application/json", extra=""):
        reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
        try:
            body = fields if isinstance(fields, bytes) else json.dumps(fields).encode()
            if length is None:
                length = len(body)
            headers = (f"POST /v1/apns/{route} HTTP/1.1\r\nContent-Type: {mime}\r\n"
                       f"Content-Length: {length}\r\n{extra}\r\n")
            writer.write(headers.encode() + body)
            result = await asyncio.wait_for(reader.read(), 2)
            self.assertNotIn(TOKEN.encode(), result)
            return int(result.split()[1])
        finally:
            writer.close()
            await writer.wait_closed()

    def count(self):
        return self.db.execute("SELECT count(*) FROM devices").fetchone()[0]

    async def test_migration_preserves_receipts_and_global_admissions(self):
        legacy = self.path.with_name("legacy.db")
        db = sqlite3.connect(legacy)
        with db:
            db.execute("""CREATE TABLE devices(token TEXT PRIMARY KEY, environment TEXT NOT NULL,
                app TEXT NOT NULL, os TEXT NOT NULL, revision INTEGER NOT NULL, notified TEXT)""")
            db.executemany("INSERT INTO devices VALUES (?, 'production', '1.21.1', '26', 1, ?)",
                           [(TOKEN, "1.22.0"), ("cd"*32, None)])
            db.execute("CREATE TABLE admissions(created REAL NOT NULL)")
            db.execute("INSERT INTO admissions VALUES (?)", (time.time(),))
        db.close()
        with patch.dict(os.environ, CYDECK_APNS_DB=str(legacy), CYDECK_APNS_MAX_NEW_PER_HOUR="1"):
            for _ in range(2):
                db = apns.database()
                try:
                    rows = db.execute("SELECT token,notified,proven FROM devices ORDER BY token").fetchall()
                    self.assertEqual(rows, [(TOKEN, "1.22.0", 1), ("cd"*32, None, 0)])
                    limits = apns.AdmissionLimits()
                    self.assertEqual(apns.update(db, BODY, False, "192.0.2.1", limits), 200)
                    self.assertEqual(apns.update(db, dict(BODY, token="ef"*32), False, "192.0.2.1", limits), 429)
                finally:
                    db.close()

    async def test_registration_privacy_persistence_and_removal(self):
        self.assertEqual(await self.post(), 200)
        self.assertEqual(await self.post(), 200)
        self.assertEqual(self.count(), 1)
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode), 0o600)
        with self.db:
            self.db.execute("UPDATE devices SET app='1.21.2'")
            self.assertEqual(stat.S_IMODE(Path(str(self.path)+"-journal").stat().st_mode), 0o600)
        with patch.object(apns, "LIMIT", 1):
            self.assertEqual(await self.post(dict(BODY, token="b"*200)), 503)
            self.assertEqual(await self.post(dict(BODY, appVersion="1.21.2")), 200)
        other = apns.database()
        self.assertEqual(other.execute("SELECT app FROM devices").fetchone(), ("1.21.2",))
        other.close()
        self.assertEqual(await self.post({"token": "bad"}, "unregister"), 400)
        for _ in range(2):
            self.assertEqual(await self.post({"token": TOKEN}, "unregister"), 200)
        self.assertEqual(self.count(), 0)

    async def test_validation(self):
        for name, bad in (("token", ["b"*63, "b"*201, "B"*64, 1]), ("appVersion", ["v1.1.1", "1.1"]),
                          ("osVersion", ["0", "26.x"]), ("environment", ["sandbox", "development", "other"])):
            for value in bad:
                self.assertEqual(await self.post(dict(BODY, **{name: value})), 400)
        self.assertEqual(await self.post(dict(BODY, extra=True)), 400)
        self.assertEqual(await self.post(mime="text/plain"), 415)
        self.assertEqual(await self.post(length=513), 413)
        for length in ["", "-3", "+2", "012", "10x"]:
            self.assertEqual(await self.post(length=length), 400)
        for extra in ["Transfer-Encoding: chunked", "Content-Length: 4", "CF-Connecting-IP: unknown"]:
            self.assertEqual(await self.post(extra=extra+"\r\n"), 400)
        self.assertEqual(self.count(), 0)
        with patch.dict(os.environ, CYDECK_APNS_ALLOW_SANDBOX="1"):
            self.assertEqual(await self.post(dict(BODY, token="b"*200, environment="sandbox")), 200)

    async def test_rate_limit(self):
        for _ in range(30):
            self.assertEqual(await self.post(), 200)
        self.assertEqual(await self.post(), 429)
        self.assertEqual(await self.post(extra="CF-Connecting-IP: 192.0.2.1\r\n"), 200)
        self.server.window -= 61
        self.assertEqual(await self.post(), 200)

    async def test_notification_fanout_and_pruning(self):
        for i, reason in enumerate(["ok", "gone", "bad", "keep", "old", "current", "sandbox"]):
            fields = dict(BODY, token=str(i)*64)
            if reason == "old":
                fields["osVersion"] = "15.7"
            if reason == "current":
                fields["appVersion"] = "1.22.0"
            if reason == "sandbox":
                fields["environment"] = "sandbox"
            with patch.dict(os.environ, CYDECK_APNS_ALLOW_SANDBOX="1"):
                self.assertEqual(await self.post(fields), 200)
        seen = []
        async def send(urls, headers, payload):
            return [check(url, headers, payload) for url in urls]

        def check(url, headers, payload):
            key = url[-1]
            seen.append(key)
            host = "api.sandbox.push.apple.com" if key == "6" else "api.push.apple.com"
            self.assertEqual(url, f"https://{host}/3/device/" + key*64)
            self.assertEqual(headers["authorization"], "bearer fake")
            self.assertEqual(headers["apns-topic"], "com.oozoofrog.cydeck")
            self.assertEqual(headers["apns-push-type"], "background")
            self.assertEqual(headers["apns-priority"], "5")
            self.assertAlmostEqual(int(headers["apns-expiration"]), time.time()+86400, delta=2)
            self.assertEqual(headers["apns-collapse-id"], "cydeck-update-1.22.0")
            self.assertEqual(json.loads(payload), {"aps": {"content-available": 1},
                             "cydeck": {"version": "1.22.0", "minimum_system_version": "26.0"}})
            return {"1": (410, "Unregistered"), "2": (400, "BadDeviceToken"),
                    "3": (400, "BadTopic")}.get(key, (200, None))
        provider = Mock()
        provider.jwt.return_value = "fake"
        sender = apns.Sender(self.db, provider, send)
        with patch.dict(os.environ, CYDECK_APNS_ALLOW_SANDBOX="1"):
            self.assertEqual(await sender.dispatch("1.22.0", "26.0"), 1)
        self.assertCountEqual(seen, "01236")
        seen.clear()
        self.assertEqual(self.count(), 5)
        self.assertEqual(await sender.dispatch("1.22.0", "26.0"), 1)
        self.assertEqual(seen, ["3"])

    async def test_ipv6_prefix_and_hourly_admissions(self):
        for i in range(30):
            self.assertEqual(await self.post(extra=f"CF-Connecting-IP: 2001:db8::{i+1}\r\n"), 200)
        self.assertEqual(await self.post(extra="CF-Connecting-IP: 2001:db8::ffff\r\n"), 429)
        self.assertEqual(await self.post(extra="CF-Connecting-IP: 2001:db8:0:1::1\r\n"), 200)
        self.assertEqual(await self.post(extra="CF-Connecting-IP: fe80::1%en0\r\n"), 400)
        with patch.dict(os.environ, CYDECK_APNS_MAX_NEW_PER_HOUR="2"):
            self.server.limits = apns.AdmissionLimits()
            second = dict(BODY, token="cd"*32)
            self.assertEqual(await self.post(second), 200)
            self.assertEqual(await self.post(dict(second, appVersion="1.22.0")), 200)
            self.assertEqual(await self.post({"token": TOKEN}, "unregister"), 200)
            self.assertEqual(await self.post(extra="CF-Connecting-IP: 192.0.2.5\r\n"), 429)
            other = apns.database()
            try:
                self.assertEqual(apns.update(other, BODY, False, "192.0.2.5", self.server.limits), 429)
                with other:
                    other.execute("UPDATE admissions SET created=created-3601")
            finally:
                other.close()
            self.assertEqual(await self.post(), 200)

    async def test_two_clients_cannot_use_global_budget_and_updates_are_free(self):
        async def register(ip, number, app="1.21.1"):
            return await self.post(dict(BODY, token=f"{number:064x}", appVersion=app),
                                   extra=f"CF-Connecting-IP: {ip}\r\n")

        self.assertEqual(self.server.limits.total, 2000)
        for i in range(10):
            self.assertEqual(await register("192.0.2.1", i), 200)
            self.assertEqual(await register(f"2001:db8::{i+1}", i+10), 200)
        self.server.window -= 61
        self.assertEqual(await register("::ffff:192.0.2.1", 20), 429)
        self.assertEqual(await register("2001:db8::ffff", 21), 429)
        self.assertEqual(await register("192.0.2.1", 0, "1.21.2"), 200)
        self.assertEqual(await register("2001:db8::aaaa", 10, "1.21.2"), 200)
        self.assertEqual(self.db.execute("SELECT count(*) FROM admissions").fetchone()[0], 20)
        self.assertEqual(await register("::ffff:192.0.2.2", 20), 200)
        self.assertEqual(await register("2001:db8:0:1::1", 21), 200)

    async def test_custom_client_budget_survives_removal_and_restart_then_expires(self):
        with patch.dict(os.environ, CYDECK_APNS_MAX_NEW_PER_IP_PER_HOUR="1"):
            self.server.limits = apns.AdmissionLimits()
            self.assertEqual(await self.post(), 200)
            self.assertEqual(await self.post({"token": TOKEN}, "unregister"), 200)
            other = apns.database()
            try:
                self.assertEqual(apns.update(other, BODY, False, "127.0.0.1", apns.AdmissionLimits()), 429)
                with other:
                    other.execute("UPDATE admissions SET created=created-3601")
            finally:
                other.close()
            self.assertEqual(await self.post(), 200)

    async def test_invalid_hourly_config_warns_at_startup_and_uses_defaults(self):
        for value in ("invalid", "0", "-1"):
            with patch.dict(os.environ, CYDECK_APNS_MAX_NEW_PER_HOUR=value,
                            CYDECK_APNS_MAX_NEW_PER_IP_PER_HOUR=value):
                with self.assertLogs(level="WARNING") as logs:
                    limits = server.Releases(self.db).limits
                self.assertEqual((limits.per_client, limits.total), (10, 2000))
                self.assertEqual(len(logs.output), 2)
                self.assertIn("CYDECK_APNS_MAX_NEW_PER_IP_PER_HOUR", logs.output[0])
                self.assertIn("CYDECK_APNS_MAX_NEW_PER_HOUR", logs.output[1])
                self.server.limits = limits
                self.assertEqual(await self.post(dict(BODY, token=f"{self.count():064x}")), 200)

    async def test_strict_json_and_token_bytes(self):
        duplicate = b'{"token":"bad",' + apns.compact(BODY)[1:]
        for body in [duplicate, b"not JSON", b"[]", b"\xff"]:
            self.assertEqual(await self.post(body), 400)
        self.assertEqual(await self.post(extra="Content-Encoding: gzip\r\n"), 400)
        self.assertEqual(await self.post(dict(BODY, token="a"*65)), 400)
        self.assertEqual(await self.post({"token": "a"*199}, "unregister"), 400)
        self.assertEqual(self.count(), 0)

    def populate(self, count, start=0):
        for i in range(count):
            fields = dict(BODY, token=f"{start+i:064x}")
            self.assertEqual(apns.update(self.db, fields, False, f"192.0.2.{i+1}", self.server.limits), 200)

    def sender(self, send, pause=asyncio.sleep):
        provider = Mock()
        provider.jwt.return_value = "fake"
        return apns.Sender(self.db, provider, send, pause=pause)

    async def test_pages_and_single_retry(self):
        self.populate(2*apns.PAGE_SIZE + 3)
        calls, delays = [], []
        async def pause(delay):
            delays.append(delay)
        async def send(urls, headers, payload):
            ids = [int(url.rsplit("/", 1)[1], 16) for url in urls]
            calls.append(ids)
            results = {0: (400, "DeviceTokenNotForTopic"), 1: (429, "TooManyRequests"),
                       2: (503, "ServiceUnavailable"), 3: (403, TOKEN)}
            if len(calls) == 2:
                results[2] = (200, None)
            return [results.get(i, (200, None)) for i in ids]
        with self.assertLogs(level="INFO") as logs:
            self.assertEqual(await self.sender(send, pause).dispatch("1.22.0", "26"), 2)
        self.assertEqual([len(c) for c in calls], [apns.PAGE_SIZE, 2, apns.PAGE_SIZE, 3])
        self.assertEqual(calls[1], [1, 2])
        self.assertEqual(delays, [1])
        self.assertEqual(self.count(), 2*apns.PAGE_SIZE + 2)
        self.assertEqual(self.db.execute("SELECT count(*) FROM devices WHERE notified IS NULL").fetchone()[0], 2)
        output = " ".join(logs.output)
        self.assertIn("(429, 'TooManyRequests'): 2", output)
        self.assertIn("(503, 'ServiceUnavailable'): 1", output)
        self.assertNotIn(TOKEN, output)

    async def test_proven_first_despite_low_sorting_bad_tokens_and_reregistration(self):
        start = 1 << 255
        proven = list(range(start, start + 2*apns.PAGE_SIZE + 3))
        self.populate(len(proven), start)
        async def accept(urls, *_):
            return [(200, None)] * len(urls)
        self.assertEqual(await self.sender(accept).dispatch("1.22.0", "26"), 0)
        token = f"{start:064x}"
        self.assertEqual(await self.post(dict(BODY, token=token, appVersion="1.22.0", osVersion="27.0")), 200)
        row = self.db.execute("SELECT app,os,proven,notified FROM devices WHERE token=?", (token,)).fetchone()
        self.assertEqual(row, ("1.22.0", "27.0", 1, "1.22.0"))
        self.populate(31)
        seen = []
        async def send(urls, headers, payload):
            ids = [int(url.rsplit("/", 1)[1], 16) for url in urls]
            seen.extend(ids)
            return [(400, "BadDeviceToken") if i < 10 else (200, None) for i in ids]
        with self.assertLogs(level="WARNING") as logs:
            self.assertGreater(await self.sender(send).dispatch("1.23.0", "26"), 0)
        self.assertEqual(seen, proven + list(range(20)))
        delivered = self.db.execute("SELECT count(*) FROM devices WHERE proven=1 AND notified='1.23.0'").fetchone()
        self.assertEqual(delivered[0], len(proven)+10)
        self.assertIn("BadDeviceToken=10 completed=20", logs.output[0])
        self.assertNotIn("0"*64, logs.output[0])
        self.assertEqual(self.db.execute("SELECT count(*) FROM devices WHERE notified IS NULL").fetchone()[0], 11)

    async def test_bad_replies_in_proven_phase_do_not_trip_or_prime_breaker(self):
        self.populate(21)
        with self.db:
            self.db.execute("UPDATE devices SET proven=1")
        self.populate(1, 21)
        seen = []
        async def send(urls, *_):
            ids = [int(url.rsplit("/", 1)[1], 16) for url in urls]
            seen.extend(ids)
            return [(400, "BadDeviceToken") if i < 20 else (200, None) for i in ids]
        self.assertEqual(await self.sender(send).dispatch("1.22.0", "26"), 0)
        self.assertEqual(seen, list(range(22)))

    async def test_breaker_waits_for_sample_and_ignores_unrelated_errors(self):
        self.populate(21)
        seen = []
        async def send(urls, headers, payload):
            seen.extend(urls)
            return [(400, "BadDeviceToken" if int(url.rsplit("/", 1)[1], 16) < 9 else "DeviceTokenNotForTopic")
                    for url in urls]
        self.assertEqual(await self.sender(send).dispatch("1.22.0", "26"), 0)
        self.assertEqual(len(seen), 21)
        self.assertEqual(self.count(), 0)

    async def test_breaker_counts_only_http_replies(self):
        self.populate(31)
        batches = []
        async def send(urls, *_):
            batches.append(len(urls))
            reply = [(400, "BadDeviceToken"), (0, "CurlError"), (200, None)][len(batches)-1]
            return [reply] * len(urls)
        with self.assertLogs(level="WARNING") as logs:
            self.assertGreater(await self.sender(send).dispatch("1.22.0", "26"), 0)
        self.assertEqual(batches, [10, 10, 10])
        self.assertIn("BadDeviceToken=10 completed=20", logs.output[0])

    async def test_failed_pages_and_sqlite_error_do_not_abort_later_rows(self):
        self.populate(3*apns.PAGE_SIZE+2)
        calls = 0
        async def send(urls, headers, payload):
            nonlocal calls
            calls += 1
            if calls == 1:
                raise OSError()
            if calls == 2:
                raise subprocess.TimeoutExpired("curl", 15)
            return [(200, None)] * len(urls)
        sender = self.sender(send)
        sender.provider.jwt.side_effect = [subprocess.TimeoutExpired("openssl", 5), "fake", "fake", "fake"]
        def busy():
            raise sqlite3.OperationalError("fixture")

        self.db.create_function("busy", 0, busy)
        blocked = f"{3*apns.PAGE_SIZE:064x}"
        self.db.execute(f"""CREATE TRIGGER fail_first BEFORE UPDATE ON devices
                         WHEN OLD.token='{blocked}' BEGIN SELECT busy(); END""")
        self.assertEqual(await sender.dispatch("1.22.0", "26"), 3*apns.PAGE_SIZE+1)
        self.assertEqual(self.db.execute("SELECT count(*) FROM devices WHERE notified IS NOT NULL").fetchone()[0], 1)

    async def test_opt_out_during_retry_skips_stale_row(self):
        self.populate(1)
        async def pause(_):
            apns.update(self.db, {"token": "0"*64}, True, "127.0.0.1", self.server.limits)
        calls = []
        async def send(urls, headers, payload):
            calls.append(len(urls))
            return [(503, "ServiceUnavailable")]
        self.assertEqual(await self.sender(send, pause).dispatch("1.22.0", "26"), 0)
        self.assertEqual(calls, [1])

    async def test_production_config_and_curl_failure_stay_private(self):
        url = "https://example.invalid/3/device/" + TOKEN
        class Process:
            returncode = 28
            async def communicate(self, config):
                self.config = config
                return b"", None
        process = Process()
        async def spawn(*args, **kwargs):
            self.assertNotIn(TOKEN, str(args))
            self.assertNotIn("secret", str(args))
            self.assertNotIn(url, str(args))
            self.assertEqual(args[args.index("--proto")+1], "=https")
            self.assertEqual(args[args.index("--noproxy")+1], "*")
            self.assertEqual(args[-2:], ("-K", "-"))
            return process
        with patch.object(asyncio, "create_subprocess_exec", spawn):
            results = await apns.transport([url, url], {"authorization": "bearer secret"}, b"{}")
            self.assertEqual(results, [(0, "CurlError")]*2)
        self.assertEqual(process.config.count(b'proto = "=https"'), 2)
        self.assertEqual(process.config.count(b"bearer secret"), 2)

    async def test_single_curl_reuses_connection_and_maps_per_transfer_results(self):
        connections = []
        received = []
        async def handle(reader, writer):
            connections.append(writer)
            try:
                for status, body in [(200, b""), (400, b'{"reason":"BadDeviceToken"}'), (200, b"[]"),
                                     (503, b"not JSON"), (200, b"")]:
                    head = await reader.readuntil(b"\r\n\r\n")
                    received.append((head, await reader.readexactly(2)))
                    writer.write(f"HTTP/1.1 {status} Test\r\nContent-Length: {len(body)}\r\n\r\n".encode()+body)
                    await writer.drain()
            except asyncio.IncompleteReadError:
                pass
            finally:
                writer.close()
        async with await asyncio.start_server(handle, "127.0.0.1", 0) as listener:
            port = listener.sockets[0].getsockname()[1]
            urls = [f"http://127.0.0.1:{port}/{i}" for i in range(5)]
            with patch.object(asyncio, "create_subprocess_exec", wraps=asyncio.create_subprocess_exec) as spawn:
                result = await apns.transport(urls, {"authorization": "bearer fake"}, b"{}", loopback=True)
                spawn.assert_called_once()
                args = spawn.call_args.args
                self.assertNotIn("fake", str(args))
                self.assertNotIn(str(port), str(args))
                self.assertIn("--http2", args)
                self.assertIn("--noproxy", args)
        self.assertEqual(len(connections), 1)
        self.assertEqual(len(received), 5)
        for i, (head, data) in enumerate(received):
            self.assertTrue(head.startswith(f"POST /{i} ".encode()))
            self.assertIn(b"authorization: bearer fake", head.lower())
            self.assertEqual(data, b"{}")
        self.assertEqual(result, [(200, None), (400, "BadDeviceToken"), (0, "MalformedResponse"),
                                  (503, "MalformedResponse"), (200, None)])
        self.assertEqual(apns.response(b"", 200, 28), (0, "CurlError"))

    async def test_late_replies_cannot_delete_or_prove_new_registration(self):
        for reply in [(410, "Unregistered"), (200, None)]:
            self.assertEqual(await self.post(), 200)
            async def send(*_):
                self.assertEqual(await self.post(dict(BODY, osVersion="27.0")), 200)
                return [reply]
            self.assertEqual(await self.sender(send).dispatch("1.22.0", "26.0"), 0)
            row = self.db.execute("SELECT os,proven,notified FROM devices").fetchone()
            self.assertEqual(row, ("27.0", 0, None))

    async def test_no_key_dry_run_and_legacy_service(self):
        self.assertEqual(await self.post(), 200)
        with self.assertLogs(level="WARNING") as logs:
            self.assertIsNone(apns.Sender.configured(self.db))
        self.assertEqual(len(logs.output), 1)
        self.server.publish({"tag_name": "v1.22.0"})
        self.assertEqual(self.server.version, "1.22.0")
        proc = await asyncio.create_subprocess_exec(
            sys.executable, "-I", "-B", str(SCRIPTS/"apns_push.py"),
            "--version", "1.22.0", "--minimum-system-version", "26", "--dry-run",
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
        _, error = await proc.communicate()
        self.assertEqual(proc.returncode, 0)
        self.assertIn(b"eligible=1", error)
        self.assertNotIn(TOKEN.encode(), error)

    async def test_dual_feed_triggers_one_dispatch_per_version(self):
        calls = []
        event = asyncio.Event()
        class Capture:
            async def dispatch(self, version, minimum):
                calls.append((version, minimum))
                event.set()
        task = asyncio.create_task(self.server.notify(Capture()))
        try:
            feed = {"tag_name": "v1.19.1", "next": {"tag_name": "v1.22.0", "minimum_system_version": "26.0"}}
            self.server.publish(feed)
            await asyncio.wait_for(event.wait(), 1)
            self.server.publish(feed)
            self.assertFalse(self.server.announce.is_set())
            self.assertEqual(calls, [("1.22.0", "26.0")])
        finally:
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)


class SignatureTests(unittest.TestCase):
    def test_minimal_and_padded_integers(self):
        raw = b"\x80" * 32
        self.assertEqual(apns.raw_signature(b"\x30\x26\x02\x21\x00"+raw+b"\x02\x01\x01"),
                         raw + b"\x00"*31 + b"\x01")
        for bad in ["", "3006020101020180", "3006020100020101", "300702020001020101",
                    "300702010102010100", "3006020101020201"]:
            with self.assertRaises(ValueError):
                apns.raw_signature(bytes.fromhex(bad))

    def test_provider_signature_and_rotation(self):
        def decode(value):
            return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        def integer(data):
            data = data.lstrip(b"\0")
            if data[0] >= 128:
                data = b"\0"+data
            return bytes([2, len(data)])+data
        with tempfile.TemporaryDirectory() as folder:
            key, public, signature = [str(Path(folder)/name) for name in ("key", "pub", "sig")]
            def openssl(*args, data=b""):
                return subprocess.run(["/usr/bin/openssl", *args], input=data, check=True,
                                      capture_output=True).stdout
            openssl("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key)
            openssl("ec", "-in", key, "-pubout", "-out", public)
            provider = apns.Provider(key, "ABCDE12345")
            jwt = provider.jwt(1000)
            self.assertEqual(provider.jwt(3900), jwt)
            self.assertNotEqual(provider.jwt(3940), jwt)
            header, claims, raw = map(decode, jwt.split("."))
            self.assertEqual(json.loads(header), {"alg": "ES256", "kid": "ABCDE12345"})
            self.assertEqual(json.loads(claims), {"iss": "HY47J4787Q", "iat": 1000})
            self.assertEqual(len(raw), 64)
            pair = integer(raw[:32])+integer(raw[32:])
            Path(signature).write_bytes(bytes([48, len(pair)])+pair)
            openssl("dgst", "-sha256", "-verify", public, "-signature", signature,
                    data=jwt.rsplit(".", 1)[0].encode())
