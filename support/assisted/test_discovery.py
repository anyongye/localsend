import asyncio
import json
import time
import unittest

from websockets.exceptions import ConnectionClosed, InvalidStatusCode
from websockets.legacy.client import connect

from discovery import Directory


def record(letter, ip):
    return json.dumps(dict(fp=letter * 64, ip=ip, port=53317, ts=int(time.time()), mac="c" * 64))


class DiscoveryTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.room = Directory("a" * 64)
        self.server = await self.room.listen(0)
        self.url = f"ws://127.0.0.1:{self.server.sockets[0].getsockname()[1]}/v1/pair"

    async def asyncTearDown(self):
        self.server.close()
        await self.server.wait_closed()
        self.assertFalse(self.room.peers)

    def client(self, token="a" * 64):
        return connect(
            self.url, extra_headers={"Authorization": "Bearer " + token})

    async def test_pair_change_and_leave(self):
        async with self.client() as a, self.client() as b:
            await a.send(record("A", "100.64.128.21"))
            self.assertIsNone(json.loads(await a.recv()))
            await b.send(record("B", "100.64.131.42"))
            self.assertEqual(json.loads(await b.recv())["ip"], "100.64.128.21")
            self.assertEqual(json.loads(await a.recv())["ip"], "100.64.131.42")
            async with connect(self.url, extra_headers={
                "Authorization": "Bearer " + "a" * 64, "X-LocalSend-Directory": "2"
            }) as third:
                await third.send(record("C", "192.168.1.2"))
                self.assertEqual(len(json.loads(await third.recv())), 2)
                self.assertEqual(json.loads(await a.recv())["fp"], "B" * 64)
                await b.recv()
            await a.recv()
            await b.recv()
            await asyncio.sleep(1.05)
            await b.send(record("B", "100.64.145.3"))
            self.assertEqual(json.loads(await a.recv())["ip"], "100.64.145.3")
            await b.close()
            self.assertIsNone(json.loads(await a.recv()))

    async def test_invalid(self):
        with self.assertRaises(InvalidStatusCode) as caught:
            async with self.client("b" * 64):
                self.fail()
        self.assertEqual(caught.exception.status_code, 403)
        for bad in [record("A", "127.0.0.1"), record("A", "8.8.8.8"), "{}", "x" * 1024]:
            async with self.client() as client:
                await client.send(bad)
                with self.assertRaises(ConnectionClosed):
                    await client.recv()


if __name__ == "__main__":
    unittest.main()
