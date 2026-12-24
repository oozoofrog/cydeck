"""Validate the update asset and bind its two images to public GitHub releases."""
import hashlib
import json
import re
import urllib.request
from urllib.parse import urlsplit

API = "https://api.github.com/repos/oozoofrog/cydeck/releases"
DOWNLOAD = "https://github.com/oozoofrog/cydeck/releases/download"
NUMBER = r"(?:0|[1-9][0-9]{0,3})"
VERSION = re.compile(rf"v{NUMBER}\.{NUMBER}\.{NUMBER}")
LIMIT = 4096


def version(tag):
    if not isinstance(tag, str) or not VERSION.fullmatch(tag):
        raise ValueError("Invalid release tag")
    return tuple(map(int, tag[1:].split(".")))


def system(value):
    if not isinstance(value, str) or not re.fullmatch(rf"[1-9][0-9]{{0,3}}(?:\.{NUMBER}){{0,2}}", value):
        raise ValueError("Invalid minimum_system_version")
    return tuple(map(int, (value + ".0.0").split(".")[:3]))


def manifest_from_feed(data):
    """Extract just the official image from GitHub's release object."""
    if not isinstance(data, dict) or data.get("draft") is not False or data.get("prerelease") is not False:
        return None
    tag = data.get("tag_name")
    if not isinstance(tag, str) or not VERSION.fullmatch(tag):
        return None
    name = f"Cydeck-{tag[1:]}-universal.dmg"
    for asset in data.get("assets", []):
        if (asset.get("name") == name and asset.get("browser_download_url") == f"{DOWNLOAD}/{tag}/{name}"
                and isinstance(asset.get("digest"), str) and re.fullmatch(r"sha256:[0-9a-f]{64}", asset["digest"])
                and type(asset.get("size")) is int and 0 < asset["size"] <= 256_000_000):
            return {"tag_name": tag, "draft": False, "prerelease": False, "assets": [{
                key: asset[key] for key in ("name", "browser_download_url", "size", "digest")
            }]}
    return None


def encode(feed):
    data = (json.dumps(feed, separators=(",", ":")) + "\n").encode("ascii")
    if len(data) > LIMIT:
        raise ValueError("Update feed exceeds 4096 bytes")
    return data


def validate(feed):
    outer = manifest_from_feed(feed)
    if not outer:
        raise ValueError("Missing bridge image")
    if "minimum_system_version" in feed:
        if system(feed["minimum_system_version"]) != (14, 0, 0):
            raise ValueError("Outer image must support macOS 14")
        outer["minimum_system_version"] = feed["minimum_system_version"]
    elif version(feed["tag_name"]) > (1, 19, 0) or "next" in feed:
        raise ValueError("Missing bridge minimum")
    if "next" in feed:
        newer = feed["next"]
        image = manifest_from_feed(newer)
        if (not image or version(newer["tag_name"]) <= version(outer["tag_name"])
                or system(newer.get("minimum_system_version")) < (26, 0, 0)):
            raise ValueError("Invalid next release")
        outer["next"] = dict(image, minimum_system_version=newer["minimum_system_version"])
    if feed != outer:
        raise ValueError("Unexpected release metadata")
    encode(feed)
    return feed


def _read(url, accept, limit):
    request = urllib.request.Request(url, headers={
        "Accept": accept, "User-Agent": "Cydeck-Release-Server", "Cache-Control": "no-cache",
    })
    with urllib.request.urlopen(request, timeout=15) as response:
        target = urlsplit(response.geturl())
        asset = accept == "application/octet-stream"
        if response.status != 200 or (response.geturl() != url and not (
                asset and target.scheme == "https" and target.hostname == "release-assets.githubusercontent.com")):
            raise ValueError("Unexpected release response")
        data = response.read(limit + 1)
        if len(data) > limit:
            raise ValueError("Oversized release response")
        return data


def published(tag=None):
    """Use the asset API so the fallback never reconstructs a flat feed from the latest DMG."""
    if tag is not None:
        version(tag)
    url = API + ("/latest" if tag is None else "/tags/" + tag)
    release = json.loads(_read(url, "application/vnd.github+json", 1024 * 1024))
    image = manifest_from_feed(release)
    if not image or (tag and image["tag_name"] != tag):
        raise ValueError("Release image is unavailable")
    asset, = [a for a in release["assets"] if a["name"] == "cydeck-update.json"]
    if type(asset["id"]) is not int or asset["id"] <= 0:
        raise ValueError("Invalid release asset ID")
    data = _read(f"{API}/assets/{asset['id']}", "application/octet-stream", LIMIT)
    if asset["size"] != len(data) or asset["digest"] != "sha256:" + hashlib.sha256(data).hexdigest():
        raise ValueError("Update feed digest mismatch")
    feed = validate(json.loads(data))
    if image != manifest_from_feed(feed.get("next", feed)):
        raise ValueError("Feed does not match the published image")
    if "next" in feed:
        if tag is not None or published(feed["tag_name"]) != {k: v for k, v in feed.items() if k != "next"}:
            raise ValueError("Bridge does not match its published release")
    return feed
