"""Checks the receiver against pyatv, an AirPlay client that shares no code with it.

Usage: python tools/interop_pyatv.py <path to the built "headless" example>
Needs: pip install pyatv==0.18.0 srptools==1.0.1 (pyatv 0.18.0 breaks with srptools 2)
"""
import asyncio
import plistlib
import re
import subprocess
import sys

import pyatv
from pyatv.auth.hap_pairing import NO_CREDENTIALS, TRANSIENT_CREDENTIALS, parse_credentials
from pyatv.const import Protocol
from pyatv.protocols.airplay.auth import verify_connection
from pyatv.support.http import http_connect


async def start(binary, profile):
    p = await asyncio.create_subprocess_exec(
        binary, profile, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    lines, seen = asyncio.Queue(), []

    async def pump():
        while line := await p.stdout.readline():
            seen.append(line.decode().strip())
            await lines.put(seen[-1])
    task = asyncio.create_task(pump())

    async def until(pattern):
        while True:
            if m := re.search(pattern, await asyncio.wait_for(lines.get(), 10)):
                return m
    return p, until, task


async def stop(p, task):
    p.stdin.write(b"\n")
    await asyncio.wait_for(p.wait(), 10)
    await task


async def find(loop):
    for _ in range(4):
        for conf in await pyatv.scan(loop, timeout=3):
            if conf.name == "Nearglass test":
                return conf
    raise SystemExit("FAIL: not found over mDNS")


async def encrypted_info(conf, credentials):
    connection = await http_connect(str(conf.address), conf.get_service(Protocol.AirPlay).port)
    try:
        await verify_connection(credentials, connection)
        r = await connection.get("/info")
        info = r.body if isinstance(r.body, dict) else plistlib.loads(r.body)
        assert info["name"] == "Nearglass test", info
        r = await connection.send_and_receive("SETUP", "rtsp://x/1", protocol="RTSP/1.0", allow_error=True,
                                              content_type="application/x-apple-binary-plist",
                                              body=plistlib.dumps({"timingProtocol": "None"}, fmt=plistlib.FMT_BINARY))
        assert r.code == 200, r
    finally:
        connection.close()


async def main(binary):
    loop = asyncio.get_running_loop()

    p, until, task = await start(binary, "A")
    await until(r"port \d+")
    conf = await find(loop)
    print("ok  found over mDNS:", conf.get_service(Protocol.AirPlay).properties["features"])
    await encrypted_info(conf, TRANSIENT_CREDENTIALS)
    print("ok  paired without a code, encrypted requests work")
    await stop(p, task)

    p, until, task = await start(binary, "B")
    await until(r"port \d+")
    conf = await find(loop)
    pairing = await pyatv.pair(conf, Protocol.AirPlay, loop)
    await pairing.begin()
    code = (await until(r'ShowCode \{ code: "(\d{4})"'))[1]
    pairing.pin(code)
    await pairing.finish()
    assert pairing.has_paired
    credentials = parse_credentials(pairing.service.credentials)
    await pairing.close()
    print("ok  paired with the code on screen")
    await encrypted_info(conf, credentials)
    print("ok  recognised again without a code")
    await stop(p, task)


asyncio.run(main(sys.argv[1]))
