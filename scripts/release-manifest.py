#!/usr/bin/env python3
"""Produce the small public update feed from the final, stapled DMG."""
import argparse
import hashlib
import http.client
import json
import os
import plistlib
import re
from pathlib import Path

from release_feed import LIMIT, encode, published, system, validate, version


def manifest(image):
    match = re.fullmatch(r"Cydeck-((?:0|[1-9]\d{0,3})(?:\.(?:0|[1-9]\d{0,3})){2})-universal\.dmg",
                         image.name, re.ASCII)
    if not match or not 0 < image.stat().st_size <= 256_000_000:
        raise ValueError("Expected a versioned Cydeck universal disk image")
    tag = "v" + match.group(1)
    sha = hashlib.sha256()
    with image.open("rb") as src:
        for chunk in iter(lambda: src.read(1024 * 1024), b""):
            sha.update(chunk)
    return {"tag_name": tag, "draft": False, "prerelease": False, "assets": [{
        "name": image.name, "size": image.stat().st_size, "digest": "sha256:" + sha.hexdigest(),
        "browser_download_url": f"https://github.com/oozoofrog/cydeck/releases/download/{tag}/{image.name}",
    }]}


def preflight(tag, minimum, bridge_tag=None):
    target = version(tag)
    if system(minimum) == (14, 0, 0):
        if "next" in published():
            raise ValueError("A standalone macOS 14 release would remove next from the live feed")
        return None
    if system(minimum) < (26, 0, 0):
        raise ValueError("Expected a macOS 14 bridge or a macOS 26+ release")
    if not bridge_tag:
        raise ValueError("Set CYDECK_BRIDGE_TAG to the published macOS 14 bridge release")
    if version(bridge_tag) >= target:
        raise ValueError("The new release must be newer than CYDECK_BRIDGE_TAG")
    bridge = validate(published(bridge_tag))
    if "next" in bridge or "minimum_system_version" not in bridge or bridge["tag_name"] != bridge_tag:
        raise ValueError("Expected a standalone bridge release with an OS minimum")
    return bridge


def build(image, minimum, bridge_tag=None):
    release = dict(manifest(image), minimum_system_version=minimum)
    bridge = preflight(release["tag_name"], minimum, bridge_tag)
    return validate(dict(bridge, next=release) if bridge else release)


def check_fallback(feed):
    if "next" not in feed:
        return
    server = http.client.HTTPConnection("127.0.0.1", 48562, timeout=5)
    try:
        try:
            server.request("GET", "/v1/releases", headers={"Accept": "application/json"})
        except ConnectionRefusedError as error:
            raise ValueError("Start the transition server before publishing") from error
        response = server.getresponse()
        if response.status == 503 and response.reason == "Busy":
            raise ValueError("The local release server is busy. Retry the publication check later.")
        if response.status == 503:
            raise ValueError("The local release server has no current feed. "
                             "Refresh it with SIGUSR1 before publishing.")
        if response.status != 200:
            raise ValueError(f"Unexpected local release server response: {response.status}")
        data = response.read(LIMIT + 1)
        if len(data) > LIMIT:
            raise ValueError("Oversized local release feed")
        local = json.loads(data)
        if not isinstance(local, dict) or "minimum_system_version" not in local:
            raise ValueError("Update the local release server before publishing a dual feed")
        validate(local)
        if {k: v for k, v in local.items() if k != "next"} != {k: v for k, v in feed.items() if k != "next"}:
            raise ValueError("Local and staged bridge releases differ")
    finally:
        server.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path, nargs="?")
    parser.add_argument("--preflight", action="store_true")
    parser.add_argument("plist", type=Path)
    parser.add_argument("--check-tag")
    parser.add_argument("--check-server", action="store_true")
    args = parser.parse_args()
    info = plistlib.loads(args.plist.read_bytes())
    tag = "v" + info["CFBundleShortVersionString"]
    if args.preflight:
        preflight(tag, info["LSMinimumSystemVersion"], os.getenv("CYDECK_BRIDGE_TAG"))
        raise SystemExit(0)
    if not args.image or args.image.name != f"Cydeck-{tag[1:]}-universal.dmg":
        raise SystemExit("Release image and app version do not match")
    feed = args.image.with_name("cydeck-update.json")
    release = build(args.image, info["LSMinimumSystemVersion"], os.getenv("CYDECK_BRIDGE_TAG"))
    data = encode(release)
    if args.check_tag is None:
        feed.write_bytes(data)
    elif args.check_tag != tag or feed.read_bytes() != data:
        raise SystemExit("Release tag, image and manifest do not match")
    if args.check_server:
        check_fallback(release)
