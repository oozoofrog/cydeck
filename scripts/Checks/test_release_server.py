import hashlib
import importlib.util
import json
import os
import plistlib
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


class ReleaseFeedTests(unittest.TestCase):
    def test_registry_description_fits_the_limit(self):
        path = Path(__file__).resolve().parents[2] / "server.json"
        description = json.loads(path.read_text(encoding="utf-8"))["description"]
        self.assertLessEqual(len(description), 100)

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
            self.assertNotEqual(check("--check-tag", "v1.19.1", "--check-server"), 0)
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


if __name__ == "__main__":
    unittest.main()
