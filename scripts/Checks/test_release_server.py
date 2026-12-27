import asyncio
import hashlib
import importlib.util
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_feed


def load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).resolve().parents[1] / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


server = load("release-server")


class ReleaseFeedTests(unittest.IsolatedAsyncioTestCase):
    def test_registry_description_fits_the_limit(self):
        path = Path(__file__).resolve().parents[2] / "server.json"
        description = json.loads(path.read_text(encoding="utf-8"))["description"]
        self.assertLessEqual(len(description), 100)

    def test_isolated_deployment(self):
        with tempfile.TemporaryDirectory() as root:
            scripts = Path(__file__).resolve().parents[1]
            for name in ("apns_push.py", "release-server.py", "release_feed.py"):
                shutil.copyfile(scripts / name, Path(root) / name)
            subprocess.run(["python3", "-I", "-B", "-c",
                            "import runpy; runpy.run_path('release-server.py')"], cwd=root, check=True)
            self.assertEqual(sorted(os.listdir(root)), ["apns_push.py", "release-server.py", "release_feed.py"])

    def test_only_public_official_images(self):
        with tempfile.TemporaryDirectory() as root:
            image = Path(root) / "Cydeck-1.11.0-universal.dmg"
            image.write_bytes(b"image")
            release = load("release-manifest").manifest(image)
        self.assertEqual(release_feed.manifest_from_feed(dict(release, body="excluded")), release)
        for field in ("draft", "prerelease"):
            self.assertIsNone(release_feed.manifest_from_feed(dict(release, **{field: True})))
        for field, invalid in (("size", 0), ("digest", "bad"), ("browser_download_url", "https://other.example/")):
            asset = dict(release["assets"][0], **{field: invalid})
            self.assertIsNone(release_feed.manifest_from_feed(dict(release, assets=[asset])))

    def releases_for_test(self, root):
        generator = load("release-manifest")
        old = root / "Cydeck-1.19.1-universal.dmg"
        new = root / "Cydeck-1.20.0-universal.dmg"
        old.write_bytes(b"bridge")
        new.write_bytes(b"next")
        with patch.object(generator, "published", return_value={}) as latest:
            bridge = generator.build(old, "14.0")
            latest.assert_called_once_with()
        with patch.object(generator, "published", return_value=bridge) as lookup:
            feed = generator.build(new, "26.0", "v1.19.1")
            lookup.assert_called_once_with("v1.19.1")
        return bridge, feed

    def test_bridge_is_required_before_building_the_new_feed(self):
        generator = load("release-manifest")
        with tempfile.TemporaryDirectory() as root:
            path = Path(root)
            bridge, feed = self.releases_for_test(path)
            image = path / "Cydeck-1.20.0-universal.dmg"
            with self.assertRaises(ValueError):
                generator.build(image, "26.0")
            for bad in ("", "026.0", "26.0.", "26.-1", "26.0.0.0", "15", "26b", "14.1"):
                with self.subTest(bad=bad), self.assertRaises(ValueError), patch.object(generator, "published", return_value=bridge):
                    generator.build(image, bad, "v1.19.1")
            with patch.object(generator, "published", return_value=bridge), self.assertRaises(ValueError):
                generator.build(path / "Cydeck-1.19.1-universal.dmg", "26", "v1.19.1")
            self.assertEqual(feed["tag_name"], "v1.19.1")
            self.assertEqual(feed["next"]["tag_name"], "v1.20.0")
            self.assertLessEqual(len(release_feed.encode(feed)), 4096)
            with self.assertRaises(ValueError):
                release_feed.encode(dict(feed, extra="x" * 4096))
            with self.assertRaises(ValueError):
                release_feed.validate(feed["next"])
            with self.assertRaises(ValueError):
                release_feed.validate(dict(feed, next=dict(feed["next"], assets=[])))

    def test_preflight_checks_the_published_tag_without_an_image(self):
        generator = load("release-manifest")
        with tempfile.TemporaryDirectory() as root:
            bridge, dual = self.releases_for_test(Path(root))
        with patch.object(generator, "published", return_value=bridge) as lookup:
            for tag in (None, "v1.20.0", "v1.20.1"):
                with self.assertRaises(ValueError):
                    generator.preflight("v1.20.0", "26.0", tag)
            lookup.assert_not_called()
            self.assertEqual(generator.preflight("v1.20.0", "26.0", "v1.19.1"), bridge)
            with self.assertRaises(ValueError):
                generator.preflight("v1.20.0", "26.0", "v1.19.2")
            lookup.return_value = dual
            with self.assertRaises(ValueError):
                generator.preflight("v1.20.0", "26.0", "v1.19.1")

    def test_dual_feed_requires_a_live_matching_bridge(self):
        generator = load("release-manifest")
        with tempfile.TemporaryDirectory() as root:
            bridge, dual = self.releases_for_test(Path(root))
        with patch("http.client.HTTPConnection") as connect:
            generator.check_fallback(bridge)
            connect.assert_not_called()
            server = connect.return_value
            response = server.getresponse.return_value
            response.status = 200
            response.read.return_value = release_feed.encode(bridge)
            generator.check_fallback(dual)
            connect.assert_called_once_with("127.0.0.1", 48562, timeout=5)
            server.request.assert_called_once_with("GET", "/v1/releases", headers={"Accept": "application/json"})
            response.read.return_value = release_feed.encode(dual)
            generator.check_fallback(dual)
            asset = dict(bridge["assets"][0], digest="sha256:" + "f"*64)
            response.read.return_value = release_feed.encode(dict(bridge, assets=[asset]))
            with self.assertRaisesRegex(ValueError, "bridge releases differ"):
                generator.check_fallback(dual)
            response.read.return_value = b'{"tag_name":"v1.19.0"}'
            with self.assertRaisesRegex(ValueError, "Update the local"):
                generator.check_fallback(dual)
            response.status = 503
            response.reason = "Busy"
            with self.assertRaisesRegex(ValueError, "busy"):
                generator.check_fallback(dual)
            response.reason = "Stale"
            with self.assertRaises(ValueError) as caught:
                generator.check_fallback(dual)
            self.assertEqual(str(caught.exception), "The local release server has no current feed. "
                             "Refresh it with SIGUSR1 before publishing.")
            response.status = 404
            with self.assertRaises(ValueError):
                generator.check_fallback(dual)
            server.request.side_effect = ConnectionRefusedError()
            with self.assertRaises(ValueError):
                generator.check_fallback(dual)
            server.request.side_effect = TimeoutError()
            with self.assertRaises(TimeoutError):
                generator.check_fallback(dual)

    def test_bridge_cannot_flatten_a_live_dual_feed(self):
        generator = load("release-manifest")
        with tempfile.TemporaryDirectory() as root:
            _, dual = self.releases_for_test(Path(root))
            with patch.object(generator, "published", return_value=dual), self.assertRaisesRegex(ValueError, "remove next"):
                generator.build(Path(root) / "Cydeck-1.19.1-universal.dmg", "14.0")

    def test_publish_check_recomputes_the_staged_feed(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            bridge, _ = self.releases_for_test(folder)
            image = folder / "Cydeck-1.19.1-universal.dmg"
            image.write_bytes(b"bridge")
            plist = folder / "Info.plist"
            info = dict(CFBundleShortVersionString="1.19.1", LSMinimumSystemVersion="14.0")
            plist.write_bytes(plistlib.dumps(info))
            bridge_json = json.dumps(bridge)
            # Exercise argument parsing and file checks without consulting the public release.
            runner = ("import json,runpy,sys; sys.argv.pop(0); sys.path.insert(0,sys.argv.pop(0)); "
                      "bridge=json.loads(sys.argv.pop(0)); import release_feed; "
                      "release_feed.published=lambda tag=None: bridge if tag=='v1.19.1' else {}; "
                      "runpy.run_path(sys.argv[0],run_name='__main__')")
            scripts = Path(__file__).resolve().parents[1]
            base = [sys.executable, "-B", "-c", runner, str(scripts), bridge_json, str(scripts / "release-manifest.py")]
            command = base + [str(image), str(plist)]

            def check(*args, bridge_tag=""):
                return subprocess.run(command + list(args), env=dict(os.environ, CYDECK_BRIDGE_TAG=bridge_tag),
                                      capture_output=True).returncode

            self.assertEqual(subprocess.run(base + ["--preflight", str(plist)],
                                            env=dict(os.environ, CYDECK_BRIDGE_TAG="")).returncode, 0)
            self.assertEqual(check(), 0)
            self.assertEqual(check("--check-tag", "v1.19.1"), 0)
            self.assertNotEqual(check("--check-tag", "v1.19.2"), 0)
            self.assertEqual(check("--check-tag", "v1.19.1", "--check-server"), 0)
            image.write_bytes(b"changed")
            self.assertNotEqual(check("--check-tag", "v1.19.1"), 0)
            image.write_bytes(b"bridge")
            plist.write_bytes(plistlib.dumps(dict(info, LSMinimumSystemVersion="26.0")))
            self.assertNotEqual(check("--check-tag", "v1.19.1"), 0)
            self.assertNotEqual(check(), 0)

            next_image = folder / "Cydeck-1.20.0-universal.dmg"
            next_image.write_bytes(b"next")
            plist.write_bytes(plistlib.dumps(dict(CFBundleShortVersionString="1.20.0", LSMinimumSystemVersion="26.0")))
            dual_cmd = base + [str(next_image), str(plist)]
            self.assertEqual(subprocess.run(base + ["--preflight", str(plist)],
                                            env=dict(os.environ, CYDECK_BRIDGE_TAG="v1.19.1"),
                                            capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(dual_cmd, env=dict(os.environ, CYDECK_BRIDGE_TAG="v1.19.1"),
                                            capture_output=True).returncode, 0)
            self.assertEqual(subprocess.run(dual_cmd + ["--check-tag", "v1.20.0"],
                                            env=dict(os.environ, CYDECK_BRIDGE_TAG="v1.19.1"),
                                            capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run(dual_cmd + ["--check-tag", "v1.20.0"],
                                               env=dict(os.environ, CYDECK_BRIDGE_TAG=""),
                                               capture_output=True).returncode, 0)

    def test_asset_api_verifies_both_public_images_and_never_flattens_latest(self):
        with tempfile.TemporaryDirectory() as root:
            bridge, feed = self.releases_for_test(Path(root))
        api = release_feed.API
        replies = {}

        def publish(path, image, manifest, identifier):
            raw = release_feed.encode(manifest)
            asset = dict(name="cydeck-update.json", size=len(raw), id=identifier,
                         digest="sha256:" + hashlib.sha256(raw).hexdigest())
            replies[api + path] = json.dumps(dict(image, assets=image["assets"] + [asset])).encode()
            replies[f"{api}/assets/{identifier}"] = raw

        publish("/tags/v1.19.1", bridge, bridge, 1)
        publish("/latest", feed["next"], feed, 2)
        with patch.object(release_feed, "_read", side_effect=lambda url, *_: replies[url]):
            self.assertEqual(release_feed.published(), feed)
            for url in list(replies):
                saved = replies.pop(url)
                with self.subTest(url=url), self.assertRaises(KeyError):
                    release_feed.published()
                replies[url] = saved
            replies[api + "/assets/2"] += b" "
            with self.assertRaises(ValueError):
                release_feed.published()
            publish("/latest", feed["next"], feed["next"], 2)
            with self.assertRaises(ValueError):
                release_feed.published()
            publish("/latest", feed["next"], feed, 2)
            for path in ("/latest", "/tags/v1.19.1"):
                original = replies[api + path]
                for missing in (0, 1):
                    data = json.loads(original)
                    data["assets"].pop(missing)
                    replies[api + path] = json.dumps(data).encode()
                    with self.subTest(path=path, missing=missing), self.assertRaises(ValueError):
                        release_feed.published()
                replies[api + path] = original


    async def test_new_hint_preserves_the_bridge_for_json_clients(self):
        with tempfile.TemporaryDirectory() as root:
            bridge, feed = self.releases_for_test(Path(root))
        self.releases.publish(bridge)
        stream, _ = await self.connect()
        self.assertEqual(await asyncio.wait_for(stream.readuntil(b"\n\n"), 1), b": macOS 14.0\ndata: 1.19.1\n\n")
        self.releases.publish(feed)
        self.assertEqual(await asyncio.wait_for(stream.readuntil(b"\n\n"), 1), b": macOS 26.0\ndata: 1.20.0\n\n")
        client, _ = await self.connect(accept=b"application/json")
        self.assertEqual(json.loads(await asyncio.wait_for(client.read(), 1)), feed)

    async def asyncSetUp(self):
        self.releases = server.Releases()
        self.handlers = []

        def connected(reader, writer):
            self.handlers.append(asyncio.create_task(self.releases.client(reader, writer)))

        self.local = await asyncio.start_server(connected, "127.0.0.1", 0)
        self.port = self.local.sockets[0].getsockname()[1]
        self.writers = []

    async def asyncTearDown(self):
        self.local.close()
        for writer in self.writers:
            writer.close()
            await writer.wait_closed()
        await asyncio.gather(*self.handlers)
        await self.local.wait_closed()
        self.assertEqual((self.releases.http_clients, self.releases.sse_clients), (0, 0))

    async def connect(self, request=b"GET /v1/releases", accept=b"text/event-stream"):
        r, w = await asyncio.open_connection("127.0.0.1", self.port)
        self.writers.append(w)
        w.write(request + b" HTTP/1.1\r\nHost: localhost\r\nAccept: " + accept + b"\r\n\r\n")
        return r, await asyncio.wait_for(r.readuntil(b"\r\n\r\n"), 1)

    async def test_full_legacy_stream_pool_leaves_json_and_registration_available(self):
        with tempfile.TemporaryDirectory() as root:
            _, feed = self.releases_for_test(Path(root))
            with patch.dict(os.environ, CYDECK_APNS_DB=str(Path(root)/"devices.sqlite3")):
                self.releases.db = server.apns_push.database()
            try:
                self.releases.publish(feed)
                self.assertEqual(server.MAX_SSE_CLIENTS, 512)
                for _ in range(512):
                    stream, headers = await self.connect()
                    self.assertIn(b"200 OK", headers)
                    event = await asyncio.wait_for(stream.readuntil(b"\n\n"), 1)
                    self.assertTrue(all(len(line) < 48 for line in event.splitlines()))
                self.assertEqual(self.releases.sse_clients, 512)
                _, headers = await self.connect()
                self.assertIn(b"503 Busy", headers)
                reader, headers = await self.connect(accept=b"application/json")
                self.assertIn(b"200 OK", headers)
                self.assertEqual(json.loads(await reader.read()), feed)
                fields = dict(token="af"*32, appVersion="1.21.1", osVersion="26", environment="production")
                for route, body in [("register", fields), ("unregister", {"token": fields["token"]})]:
                    response = await server.apns_push.transport(
                        [f"http://127.0.0.1:{self.port}/v1/apns/{route}"],
                        {"Content-Type": "application/json"}, json.dumps(body).encode(), loopback=True)
                    self.assertEqual(response, [(200, None)])
            finally:
                self.releases.db.close()

    async def test_maximum_version_lines_fit_legacy_decoder(self):
        self.releases.publish(dict(tag_name="v9999.9999.9999", minimum_system_version="9999.9999.9999"))
        reader, _ = await self.connect()
        event = await asyncio.wait_for(reader.readuntil(b"\n\n"), 1)
        self.assertEqual(event, b": macOS 9999.9999.9999\ndata: 9999.9999.9999\n\n")
        self.assertTrue(all(line.isascii() and len(line) < 48 for line in event.splitlines()))

    async def test_fanout_deduplication_and_reconnect(self):
        self.releases.publish({"tag_name": "v1.11.0"})
        readers = []
        for _ in range(25):
            reader, headers = await self.connect()
            self.assertIn(b"text/event-stream", headers)
            self.assertEqual(await asyncio.wait_for(reader.readuntil(b"\n\n"), 1), b"data: 1.11.0\n\n")
            readers.append(reader)
        self.releases.publish({"tag_name": "v1.11.0"})
        self.releases.publish({"tag_name": "v1.12.0"})
        reader, _ = await self.connect()
        for client in [reader] + readers:
            self.assertEqual(await asyncio.wait_for(client.readuntil(b"\n\n"), 1), b"data: 1.12.0\n\n")

    async def test_no_publication_or_admin_route(self):
        for request in (b"GET /", b"GET /v1/releases?x=1", b"POST /v1/releases", b"GET /admin"):
            _, headers = await self.connect(request)
            self.assertIn(b"404", headers)

    async def test_metadata_fallback_expires(self):
        self.releases.publish({"tag_name": "v1.12.0"})
        client, headers = await self.connect(accept=b"application/json")
        self.assertIn(b"application/json", headers)
        self.assertEqual(await asyncio.wait_for(client.read(), 1), b'{"tag_name":"v1.12.0"}')
        self.releases.fetched -= 1801
        _, headers = await self.connect(accept=b"application/json")
        self.assertIn(b"503", headers)


if __name__ == "__main__":
    unittest.main()
