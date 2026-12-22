#!/usr/bin/env python3
"""Local proxy between examples/live_voice and the Gemini Live API.

    pip install websockets
    GEMINI_API_KEY=... python3 proxy.py

Passes every message on as it is; only the API key is added, and stays on this
computer. The device side has no authentication or encryption: use it only in a
network you trust.
"""

import argparse
import asyncio
import os

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import InvalidStatus, WebSocketException

LIVE_API = (
    "wss://generativelanguage.googleapis.com/ws/"
    "google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
)


async def relay(source, destination):
    async for message in source:
        await destination.send(message)


async def bridge(device, url):
    print("device connected:", device.remote_address)
    # A close code neither side sent (1006) may not be passed on.
    code, reason = 1011, "proxy: no connection to the model"
    try:
        async with connect(url, max_size=None) as model:
            reason = "proxy: connection lost"
            tasks = [
                asyncio.create_task(relay(device, model)),
                asyncio.create_task(relay(model, device)),
            ]
            _, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in pending:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            if model.close_code not in (None, 1005, 1006):
                code, reason = model.close_code, "proxy: closed by the model"
    # What the model or an exception says may repeat the URL, and with it the key.
    except InvalidStatus as error:
        print("model: HTTP status", error.response.status_code)
    except (OSError, WebSocketException) as error:
        print("model:", type(error).__name__)
    print("session ended:", code, reason)
    await device.close(code, reason)


async def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--model-url", help="instead of the Live API, for tests")
    args = parser.parse_args()
    url = args.model_url
    if url is None:
        key = os.environ.get("GEMINI_API_KEY")
        if not key:
            parser.error("set GEMINI_API_KEY")
        url = f"{LIVE_API}?key={key}"
    async with serve(lambda device: bridge(device, url), args.host, args.port) as server:
        print(f"listening on ws://{args.host}:{args.port}")
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
