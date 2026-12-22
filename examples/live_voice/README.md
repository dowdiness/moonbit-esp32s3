# Live voice

Push-to-talk conversation with the [Gemini Live API](https://ai.google.dev/gemini-api/docs/live):
hold the button and talk, release it and listen, press it during a reply to
interrupt. Half duplex: the microphone is ignored unless the button is held.

**Not yet run on a board.** The state machine and the message handling are
tested on the host, the WebSocket client in QEMU
([record](../../docs/hardware-validation/qemu-2026-12-22-live-ws.md)); I2S input,
Wi-Fi, PSRAM and TLS to Google are only built.

## Wiring

Unplug USB before wiring. The amplifier is wired as in
[docs/audio.md](../../docs/audio.md).

| XIAO pin | GPIO | To |
| --- | --- | --- |
| D0 | 1 | INMP441 SCK |
| D1 | 2 | INMP441 WS |
| D2 | 3 | INMP441 SD |
| 3V3, GND | — | INMP441 VDD, GND; **L/R to GND** (left channel) |
| D8, D9, D10 | 7, 8, 9 | MAX98357A BCLK, LRC, DIN |
| 5V, GND | — | MAX98357A Vin, GND |
| D7 | 44 | button, other side to GND (no resistor needed) |

The pins are `microphone_pins`, `amplifier_pins` and `TALK_BUTTON_PIN` in
`board/board.mbt`. The microphone runs on I2S port 1 at 16 kHz and the amplifier on
port 0 at 24 kHz, so nothing is resampled. The user LED lights while the reply
is loud, in place of a mouth.

## Configure

```sh
just menuconfig examples/live_voice
```

- **Live voice example**: Wi-Fi, WebSocket URI, model, system instruction.
- **Component config → ESP PSRAM**: already set for the XIAO ESP32-S3 (8 MB,
  octal mode, 80 MHz) by `firmware/sdkconfig.defaults`. For a board without PSRAM,
  turn it off and lower `reply_buffer` in `main.mbt` to about 700 ms (anything
  from 200 ms works: a full buffer makes the server wait).

The settings go to `_build/esp/examples-live_voice/sdkconfig`, which git ignores and
`just clean` deletes. They are also in the firmware image, readable by anyone
who has the board: **never enter an API key.**

### With a local proxy (easiest for development)

The key stays on your computer. URI: `ws://<your computer's address>:8765`.

```sh
pip install websockets
GEMINI_API_KEY=... python3 examples/live_voice/proxy.py
```

The connection to the proxy is neither encrypted nor authenticated: trusted
networks only. On WSL2 the port must be reachable from the network (mirrored
networking or a Windows port proxy).

### Directly, with an ephemeral token

URI (one line):

```text
wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained?access_token=<token>
```

Create the token on a trusted machine
([ephemeral tokens](https://ai.google.dev/gemini-api/docs/ephemeral-tokens)). By
default it is good for one session started within a minute, too short to build
and flash: raise `newSessionExpireTime`, `expireTime` and `uses`. The server
also ends idle sessions after about two minutes, and each reconnection counts as a use. A
product would fetch a fresh token from its own server before each session.

## Run

```sh
just flash examples/live_voice
just monitor
```

Wait for `offline -> ready`, then hold the button. `session closed: <code>` is
a WebSocket close code (1008: refused or idle) or an HTTP status (403: bad or
expired token); the client reconnects every 3 s. After each reply:

| Line | Time from → to |
| --- | --- |
| `press_to_queue` | button pressed → first audio queued to send (at least one 20 ms chunk) |
| `queue_to_reply` | first audio queued → first reply audio; includes your speech |
| `release_to_reply` | button released → first reply audio: the pause you notice |
| `reply_to_speaker` | first reply audio → written to the I2S DMA ring |

An interrupted reply stops within 80 ms: what is already in the DMA ring plays
out, and recording starts after it, at the next 20 ms block. If you are hard to understand, check the INMP441's distance first: the chip
keeps the upper 16 of its 24 bits, without gain.

`esp_err_t 0x110d` or `0x1110` at start means that the NVS partition holds data
of other firmware. If you do not need it, erase the flash (`esptool erase-flash`)
and flash again.

## How it fits together

| Core 0 | Core 1 (main task) |
| --- | --- |
| Wi-Fi, lwIP, WebSocket client (TLS, JSON, Base64), sender task | button, microphone, `@conversation`, speaker |

They meet only in the two ring buffers of `live_api/native/live_session.c`. The
audio buffers are allocated once; `phase.on(event)` still returns a small array
of actions per block, freed right after.
