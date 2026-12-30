"""Private device directory. No file, alias, transfer or persistence API."""
import asyncio
import hmac
import http
import ipaddress
import json
import os
import re
import time
from pathlib import Path

from websockets.exceptions import ConnectionClosed
from websockets.legacy.server import serve

NETWORKS = tuple(ipaddress.ip_network(cidr) for cidr in os.getenv(
    "PAIR_NETWORKS", "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10").split(","))
MAX_DEVICES = 10
HEX = re.compile("[0-9a-f]{64}")


def parse(raw):
    if not isinstance(raw, str) or len(raw) > 512:
        raise ValueError
    message = json.loads(raw)
    if not isinstance(message, dict) or set(message) != {"ip", "port", "fp", "ts", "mac"}:
        raise ValueError
    if not isinstance(message["ip"], str) or not any(ipaddress.IPv4Address(message["ip"]) in net for net in NETWORKS):
        raise ValueError
    if type(message["port"]) is not int or not 1024 <= message["port"] <= 65535:
        raise ValueError
    if type(message["ts"]) is not int or abs(time.time() - message["ts"]) > 150:
        raise ValueError
    if not re.fullmatch("[0-9A-F]{64}", message["fp"]) or not HEX.fullmatch(message["mac"]):
        raise ValueError
    return message


class Directory:
    def __init__(self, token):
        if not HEX.fullmatch(token):
            raise ValueError("Invalid room credential")
        self.token = token
        self.peers = {}

    async def authorize(self, path, headers):
        if path == "/health":
            return http.HTTPStatus.OK, [("Cache-Control", "no-store")], b"ok\n"
        auth = headers.get_all("Authorization")
        if (path != "/v1/pair" or len(auth) != 1 or not auth[0].isascii()
                or not hmac.compare_digest(auth[0], "Bearer " + self.token)):
            return http.HTTPStatus.FORBIDDEN, [], b"denied\n"
        return None

    async def notify(self, exclude=None):
        for fp, (socket, _) in list(self.peers.items()):
            if fp == exclude:
                continue
            records = [r for k, (_, r) in self.peers.items() if k != fp]
            # Old clients understand one signed record or null.
            many = socket.request_headers.get_all("X-LocalSend-Directory") == ["2"]
            payload = records if many else next(iter(records), None)
            try:
                await socket.send(json.dumps(payload, separators=(",", ":")))
            except ConnectionClosed:
                pass

    async def handle(self, socket):
        fp = None
        last = None
        try:
            while True:
                raw = await asyncio.wait_for(socket.recv(), 95 if fp else 8)
                now = time.monotonic()
                if last is not None and now - last < 1:
                    raise ValueError
                last = now
                record = parse(raw)
                identity = record["fp"]
                if fp is None:
                    if identity not in self.peers and len(self.peers) >= MAX_DEVICES:
                        await socket.close(4003, "room full")
                        return
                    fp = identity
                    old = self.peers.get(fp)
                    self.peers[fp] = (socket, record)
                    if old:
                        await old[0].close(4001, "replaced")
                    if self.peers.get(fp, (None,))[0] is not socket:
                        return
                    await self.notify()
                elif fp != identity or self.peers.get(fp, (None,))[0] is not socket:
                    raise ValueError
                else:
                    self.peers[fp] = (socket, record)
                    await self.notify(fp)
        except (asyncio.TimeoutError, ValueError, TypeError, RecursionError):
            await socket.close(4002, "invalid announcement")
        except ConnectionClosed:
            pass
        finally:
            if self.peers.get(fp, (None,))[0] is socket:
                del self.peers[fp]
                await self.notify()

    def listen(self, port=8787):
        return serve(self.handle, "127.0.0.1", port, process_request=self.authorize,
                     origins=[None], max_size=512, max_queue=4, compression=None,
                     ping_interval=60, ping_timeout=20, close_timeout=3,
                     server_header=None)


async def main():
    token = Path(os.environ["CREDENTIALS_DIRECTORY"], "room").read_text().strip()
    async with Directory(token).listen():
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
