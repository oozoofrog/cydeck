#!/usr/bin/env python3
"""Broadcast public Cydeck versions. Only a local signal can request a refresh."""
import asyncio
import ipaddress
import json
import logging
import os
import re
import sqlite3
import signal
import sys
import time
from pathlib import Path

# The launch agent runs python3 -I -B, which omits the script directory.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import apns_push
from release_feed import encode, published

PORT = 48562
MAX_SSE_CLIENTS = 512
MAX_HTTP_CLIENTS = 64


def client_key(address):
    if "%" in address:
        raise ValueError("Scoped address")
    ip = ipaddress.ip_address(address)
    if ip.version == 4:
        return str(ip)
    if ip.ipv4_mapped is not None:
        return str(ip.ipv4_mapped)
    return str(ipaddress.IPv6Network((ip, 64), strict=False))


class Releases:
    def __init__(self, db=None):
        self.db = db
        self.limits = apns_push.AdmissionLimits()
        self.announce = asyncio.Event()
        self.clients = {}
        self.window = time.monotonic()
        self.version = None
        self.minimum = None
        self.manifest = None
        self.fetched = 0
        self.changed = asyncio.Event()
        self.refresh = asyncio.Event()
        self.http_clients = 0
        self.sse_clients = 0

    def publish(self, manifest):
        if manifest is None:
            return
        self.manifest = encode(manifest).rstrip(b"\n")
        self.fetched = time.monotonic()
        latest = manifest.get("next", manifest)
        self.minimum = latest.get("minimum_system_version")
        version = latest["tag_name"][1:]
        if version != self.version:
            self.version = version
            self.announce.set()
            self.changed.set()
            self.changed = asyncio.Event()
            logging.info("Serving Cydeck %s", version)

    async def notify(self, sender):
        while True:
            await self.announce.wait()
            self.announce.clear()
            version = self.version
            try:
                failures = await sender.dispatch(version, self.minimum)
                if failures:
                    logging.warning("APNs dispatch incomplete for %s", version)
            except Exception as error:
                logging.warning("APNs dispatch failed (%s)", type(error).__name__)

    async def registration(self, reader, writer, lines, remove):
        # The origin binds only to loopback. Cloudflare supplies the client IP.
        headers = {}
        for line in lines:
            key, sep, value = line.partition(b":")
            key = key.lower()
            if not sep or not re.fullmatch(rb"[a-z0-9-]+", key):
                return 400
            if key in headers and key in (b"content-length", b"content-type", b"cf-connecting-ip"):
                return 400
            headers[key] = value.strip(b" \t")
        forwarded = headers.get(b"cf-connecting-ip")
        client = client_key(forwarded.decode("ascii") if forwarded is not None
                            else writer.get_extra_info("peername")[0])
        if time.monotonic() - self.window >= 60:
            self.clients.clear()
            self.window = time.monotonic()
        if len(self.clients) >= 10000 and client not in self.clients:
            return 429
        self.clients[client] = self.clients.get(client, 0) + 1
        if self.clients[client] > 30:
            return 429
        if b"transfer-encoding" in headers or b"content-encoding" in headers:
            return 400
        if headers.get(b"content-type", b"").lower() != b"application/json":
            return 415
        length = headers.get(b"content-length", b"")
        if not re.fullmatch(rb"[1-9][0-9]{0,3}", length):
            return 400
        if int(length) > 512:
            return 413
        data = await asyncio.wait_for(reader.readexactly(int(length)), 5)

        def unique(pairs):
            obj = dict(pairs)
            if len(obj) != len(pairs):
                raise ValueError()
            return obj

        fields = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
        if self.db is None:
            return 503
        return apns_push.update(self.db, fields, remove, client, self.limits)

    async def monitor(self):
        while True:
            self.refresh.clear()
            try:
                self.publish(await asyncio.to_thread(published))
            except Exception as error:
                logging.warning("Release lookup failed (%s)", type(error).__name__)
            try:
                # Publishing on the Mac signals this job immediately. This
                # backstop also covers releases published from another machine.
                await asyncio.wait_for(self.refresh.wait(), 900)
            except asyncio.TimeoutError:
                pass

    async def client(self, reader, writer):
        self.http_clients += 1
        streaming = False
        disconnected = None
        try:
            if self.http_clients > MAX_HTTP_CLIENTS:
                writer.write(b"HTTP/1.1 503 Busy\r\nConnection: close\r\n\r\n")
                return
            headers = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 5)
            request, *lines = headers[:-4].split(b"\r\n")
            if request in (b"POST /v1/apns/register HTTP/1.1", b"POST /v1/apns/unregister HTTP/1.1"):
                try:
                    status = await self.registration(reader, writer, lines, b"/unregister " in request)
                except ValueError:
                    status = 400
                except sqlite3.Error:
                    status = 503
                reason = {200: "OK", 400: "Bad Request", 413: "Too Large", 415: "Unsupported Media Type",
                          429: "Too Many Requests", 503: "Unavailable"}[status]
                writer.write(f"HTTP/1.1 {status} {reason}\r\nContent-Length: 0\r\n"
                             "Cache-Control: no-store\r\nConnection: close\r\n\r\n".encode("ascii"))
                await asyncio.wait_for(writer.drain(), 5)
                return
            if request != b"GET /v1/releases HTTP/1.1":
                writer.write(b"HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n")
                return
            if b"accept: application/json" in headers.lower().split(b"\r\n"):
                # Never fetch upstream on a client request. Fail closed on stale data.
                if self.manifest is None or time.monotonic() - self.fetched > 1800:
                    writer.write(b"HTTP/1.1 503 Stale\r\nConnection: close\r\n\r\n")
                    return
                writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                             b"Cache-Control: no-store\r\nVary: Accept\r\nConnection: close\r\n\r\n"
                             + self.manifest)
                await asyncio.wait_for(writer.drain(), 5)
                return
            if self.sse_clients >= MAX_SSE_CLIENTS:
                writer.write(b"HTTP/1.1 503 Busy\r\nConnection: close\r\n\r\n")
                return
            streaming = True
            self.http_clients -= 1
            self.sse_clients += 1
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
                         b"Cache-Control: no-store, no-transform\r\n"
                         b"X-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n")
            disconnected = asyncio.create_task(reader.read(1))
            last = None
            while not disconnected.done():
                changed = self.changed
                if last != self.version and time.monotonic() - self.fetched <= 1800:
                    last = self.version
                    if self.minimum:
                        writer.write(f": macOS {self.minimum}\n".encode("ascii"))
                    writer.write(f"data: {last}\n\n".encode("ascii"))
                else:
                    writer.write(b": keepalive\n\n")
                await asyncio.wait_for(writer.drain(), 5)
                update = asyncio.create_task(changed.wait())
                try:
                    await asyncio.wait([update, disconnected], timeout=55,
                                       return_when=asyncio.FIRST_COMPLETED)
                finally:
                    update.cancel()
        except (asyncio.TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError, OSError):
            pass
        finally:
            writer.close()
            if streaming:
                self.sse_clients -= 1
            else:
                self.http_clients -= 1
            if disconnected is not None:
                disconnected.cancel()
                await asyncio.gather(disconnected, return_exceptions=True)


async def main():
    os.umask(0o077)
    try:
        db = apns_push.database()
    except (OSError, sqlite3.Error):
        logging.warning("APNs registry unavailable")
        db = None
    releases = Releases(db)
    sender = apns_push.Sender.configured(db) if db is not None else None
    asyncio.get_running_loop().add_signal_handler(signal.SIGUSR1, releases.refresh.set)
    server = await asyncio.start_server(releases.client, "127.0.0.1", PORT, limit=8192)
    async with server:
        if sender is None:
            await releases.monitor()
        else:
            await asyncio.gather(releases.monitor(), releases.notify(sender))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    asyncio.run(main())
