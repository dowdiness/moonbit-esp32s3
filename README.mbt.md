# moonbit-esp32s3

Run [MoonBit](https://www.moonbitlang.com) programs on the Seeed Studio
XIAO ESP32-S3 (Sense).

MoonBit's native backend generates C, and ESP-IDF v5.4.1 compiles that C into
firmware together with MoonBit's own runtime. Application logic is written in
MoonBit; C is kept to the thin layer that talks to ESP-IDF.

A complete program that flashes the user LED once a second:

```moonbit
fn main {
  let led = @esp.OutputPin(21, high=true) catch {
    error => abort("LED: \{error}")
  }
  while true {
    led.write(false) // the user LED is lit when the pin is low
    @esp.sleep_ms(80)
    led.write(true)
    @esp.sleep_ms(920)
  }
}
```

## Status

Working on a real board (2026-12-04):

- `cmd/hello` prints from MoonBit and checks that the chip computes exactly what
  the host computes, and that memory is freed.
- `cmd/blink` blinks the user LED: three short flashes every 2 seconds.
- The same `cmd/hello` checks run on an emulated ESP32-S3 (QEMU) in CI, so most
  changes can be tested without a board.

Audio (2026-12-05), measured on the board without a speaker attached:

- `cmd/audio_tone` and `examples/moondsp/demo` stream 48 kHz 16-bit stereo
  over I2S for a MAX98357A amplifier with no DMA underflow (demo: 10
  minutes) and no MoonBit allocation per block.
- `cmd/i2s_selftest` checks the I2S output on the board alone (2026-12-06):
  every sample read back intact and in order at 22.05 to 48 kHz, the API's
  error states, and BCLK and WS counted on their pins.
- One moondsp sine voice takes 60% of the CPU time at 48 kHz: moondsp
  computes in `Double`, which the ESP32-S3 runs in software.
- Not yet listened to: wire the amplifier as in [docs/audio.md](docs/audio.md).

Not yet tried: PSRAM, Wi-Fi. See the [roadmap](docs/roadmap.md).

## Quick start

You need ESP-IDF v5.4.1 (installed for `esp32s3`), MoonBit, and
[just](https://just.systems). Flashing from WSL2 uses esptool and pyserial on
the Windows side.

```sh
. ~/esp/esp-idf/export.sh   # wherever your ESP-IDF checkout is
just doctor                 # check the tools
just test                   # host tests, then cmd/hello on emulated hardware
just flash blink            # build and flash (close any serial monitor first)
just monitor                # watch the serial output (exit with Ctrl-])
```

`just test` needs QEMU once:
`python $IDF_PATH/tools/idf_tools.py install qemu-xtensa`.
Every command and setup detail is in [docs/development.md](docs/development.md).

## Writing a program

1. Create `cmd/<name>/main.mbt` with a `fn main` and a `moon.pkg` that imports
   `dowdiness/moonbit-esp32s3/esp` (copy `cmd/blink`).
2. `just build <name>`, then `just flash <name>`.

The `esp` package offers GPIO output, millisecond sleep, uptime, random numbers
and heap statistics; `i2s` and `pcm` play audio. MoonBit code runs in a single FreeRTOS task; read
[docs/architecture.md](docs/architecture.md) before adding bindings.

## Repository

| Path | Contents |
| --- | --- |
| `cmd/` | example programs (`hello`, `blink`, `audio_tone`) |
| `esp/` | MoonBit bindings to ESP-IDF |
| `i2s/`, `pcm/` | I2S audio output and 16-bit PCM blocks |
| `perf/`, `playback/`, `board/` | timing statistics, the measured playback loop, pin assignments |
| `examples/moondsp/` | separate module: moondsp demo and benchmark |
| `selftest/` | computations the firmware compares against the host |
| `firmware/` | ESP-IDF project and the MoonBit runtime component |
| `docs/` | documentation and board test records |

## Documentation

- [Development](docs/development.md): setup, commands, flashing, CI
- [Architecture](docs/architecture.md): how the build and runtime fit together, and their constraints
- [Audio](docs/audio.md): wiring the MAX98357A, testing, reading the playback reports
- [Board checklist](docs/board-checklist.md): what to check by hand on a board
- [Hardware validation](docs/hardware-validation/): dated test records
- [Roadmap](docs/roadmap.md): open questions and the plan for Sapling

## License

Apache-2.0
