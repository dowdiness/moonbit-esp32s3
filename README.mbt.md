# moonbit-esp32s3

Run [MoonBit](https://www.moonbitlang.com) native firmware on the Seeed Studio XIAO ESP32-S3 (Sense) with ESP-IDF v5.4.1. This repository verifies the toolchain and bindings on hardware on the way to a reusable ESP32 MoonBit package ([roadmap](docs/roadmap.md)).

MoonBit's native backend emits C, which ESP-IDF compiles alongside the unmodified toolchain `runtime.c` and a five-function port ([`moonbit_port.c`](components/moonbit/moonbit_port.c)). Pure packages run QuickCheck tests on the host (`moon test`), and `cmd/hello` checks host-identical math and zero leaks in QEMU CI. On the board, `cmd/blink` is 183 KB (ESP-IDF `hello_world`: 195 KB), and 48 kHz stereo I2S streams with zero DMA underflows and zero MoonBit allocations per block.

A complete program that flashes the user LED once a second:

```moonbit
fn main {
  let led = @board.UserLed() catch { error => abort("LED: \{error}") }
  while true {
    led.set_lit(true)
    @esp.sleep(@time.ms(80))
    led.set_lit(false)
    @esp.sleep(@time.ms(920))
  }
}
```

## Status

Early hardware verification (`0.1.0`, no tagged releases yet). Measurements are backed by [docs/hardware-validation/](docs/hardware-validation/):

| Program | Verified on | Key result |
| --- | --- | --- |
| `cmd/hello` | Board ([12-04](docs/hardware-validation/xiao-esp32s3-2026-12-04.md)), QEMU CI | Host-identical math (`reference check: OK`), 0 leaks (`heap check: OK`), 207 KB |
| `cmd/blink` | Board ([12-04](docs/hardware-validation/xiao-esp32s3-2026-12-04.md)) | 183 KB image, 24.7 min uptime, constant heap, RESET/USB replug |
| `cmd/i2s_selftest` | Board, no wiring ([12-06](docs/hardware-validation/xiao-esp32s3-2026-12-06-audio.md)) | Bit-for-bit loopback (22.05–48 kHz), error states, BCLK/WS +2 ppm |
| `cmd/audio_tone`, `examples/moondsp/demo` | Board, **no speaker yet** ([12-05](docs/hardware-validation/xiao-esp32s3-2026-12-05-audio.md), [12-06](docs/hardware-validation/xiao-esp32s3-2026-12-06-audio.md)) | 48 kHz stereo I2S at 240 MHz: 1% / up to 62% CPU, 1 h, 0 underflows, 0 loop allocs |
| `examples/live_voice` | Built in CI; WebSocket client in QEMU ([12-22](docs/hardware-validation/qemu-2026-12-22-live-ws.md)), **not on a board** | Push-to-talk voice conversation with the Gemini Live API ([README](examples/live_voice/README.md)) |

Not yet verified: audible playback through a wired MAX98357A ([docs/audio.md](docs/audio.md)), I2S input, PSRAM, Wi-Fi, and board panic behaviour ([docs/roadmap.md](docs/roadmap.md)).

## Quick start

Host tests (`moon test`) need MoonBit alone. Firmware builds and QEMU need ESP-IDF v5.4.1 (`esp32s3`), MoonBit, [just](https://just.systems), and QEMU; `just flash` and `just monitor` use Windows `esptool`/`pyserial` for `COM*` ports and `idf.py flash`/ESP-IDF `pyserial` otherwise (`ESPPORT` sets the default port). Full setup and `examples/moondsp` submodule steps are in [docs/development.md](docs/development.md).

```sh
# Without hardware (host tests + cmd/hello in QEMU)
. ~/esp/esp-idf/export.sh
just doctor
just test          # ends with: reference check: OK / heap check: OK / QEMU: cmd/hello passed

# With a XIAO ESP32-S3 board (close any serial monitor first)
just flash blink COM5   # or set ESPPORT; use i2s_selftest for no-wiring check (keep D3–D5 unconnected)
just monitor COM5       # exit with Ctrl-]
```

To write your own program, copy `cmd/blink` to `cmd/<name>` and run `just build <name>` / `just flash <name>`.

## Constraints

- **Single FreeRTOS task:** MoonBit refcounts are not atomic; never call MoonBit from ISRs, driver callbacks, or other tasks.
- **Software `Double`:** ESP32-S3's FPU is single-precision only (one moondsp `Double` sine voice uses 60% CPU at 48 kHz / 240 MHz; polynomial sine is 15× faster in `Float`).
- **Hardware and QEMU limits:** New ESP-IDF bindings must list `esp_idf.c` in [`components/moonbit_esp32s3/CMakeLists.txt`](components/moonbit_esp32s3/CMakeLists.txt); QEMU emulates UART0, not GPIO LEDs or I2S.

Full architecture, package layout, and constraints are in [docs/architecture.md](docs/architecture.md).

## Documentation

- [Development](docs/development.md): toolchain setup, `just` recipes, flashing, `examples/moondsp`, CI
- [Architecture](docs/architecture.md): repository layout, build pipeline, runtime port, I2S design, constraints
- [Audio](docs/audio.md): MAX98357A wiring, live telemetry reports, listening checklist
- [Board checklist](docs/board-checklist.md) and [Hardware validation](docs/hardware-validation/): manual checks and dated test records
- [Roadmap](docs/roadmap.md): unverified items and Sapling integration plan

## License

[Apache-2.0](LICENSE)
