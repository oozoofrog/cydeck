#!/usr/bin/env python3
"""Produce the small public update feed from the final, stapled DMG."""
import argparse
import hashlib
import os
import plistlib
import re
from pathlib import Path

from release_feed import encode, published, system, validate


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


def build(image, minimum, bridge_tag=None):
    release = dict(manifest(image), minimum_system_version=minimum)
    if system(minimum) == (14, 0, 0):
        return validate(release)
    if not bridge_tag:
        raise ValueError("Set CYDECK_BRIDGE_TAG to the published macOS 14 bridge release")
    bridge = published(bridge_tag)
    if "next" in bridge or "minimum_system_version" not in bridge:
        raise ValueError("Expected a standalone bridge release with an OS minimum")
    return validate(dict(bridge, next=release))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("plist", type=Path)
    parser.add_argument("--check-tag")
    args = parser.parse_args()
    info = plistlib.loads(args.plist.read_bytes())
    tag = "v" + info["CFBundleShortVersionString"]
    if args.image.name != f"Cydeck-{tag[1:]}-universal.dmg":
        raise SystemExit("Release image and app version do not match")
    feed = args.image.with_name("cydeck-update.json")
    data = encode(build(args.image, info["LSMinimumSystemVersion"], os.getenv("CYDECK_BRIDGE_TAG")))
    if args.check_tag is None:
        feed.write_bytes(data)
    elif args.check_tag != tag or feed.read_bytes() != data:
        raise SystemExit("Release tag, image and manifest do not match")
