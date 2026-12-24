#!/usr/bin/env python3
"""Broadcast public Cydeck versions. Only a local signal can request a refresh."""
import asyncio
import logging
import signal
import sys
import time
from pathlib import Path

# The launch agent runs python3 -I -B, which omits the script directory.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_feed import encode, manifest_from_feed, published

PORT = 48562
MAX_CLIENTS = 512


class Releases:
    def __init__(self):
        self.version = None
        self.minimum = None
        self.manifest = None
        self.fetched = 0
        self.changed = asyncio.Event()
        self.refresh = asyncio.Event()
        self.connections = 0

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
            self.changed.set()
            self.changed = asyncio.Event()
            logging.info("Serving Cydeck %s", version)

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
        self.connections += 1
        disconnected = None
        try:
            if self.connections > MAX_CLIENTS:
                writer.write(b"HTTP/1.1 503 Busy\r\nConnection: close\r\n\r\n")
                return
            headers = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 5)
            if headers.split(b"\r\n", 1)[0] != b"GET /v1/releases HTTP/1.1":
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
            if disconnected is not None:
                disconnected.cancel()
                await asyncio.gather(disconnected, return_exceptions=True)
            writer.close()
            self.connections -= 1


async def main():
    releases = Releases()
    asyncio.get_running_loop().add_signal_handler(signal.SIGUSR1, releases.refresh.set)
    server = await asyncio.start_server(releases.client, "127.0.0.1", PORT, limit=8192)
    async with server:
        await releases.monitor()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    asyncio.run(main())
