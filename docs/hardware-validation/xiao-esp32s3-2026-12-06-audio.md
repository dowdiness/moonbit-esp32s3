# XIAO ESP32-S3 audio validation, 2026-12-06

Follow-up to [2026-12-05](xiao-esp32s3-2026-12-05-audio.md): same board,
toolchain and firmware configuration (240 MHz), still **no amplifier or
speaker connected**.

## I2S loopback (`cmd/i2s_loopback`, now part of `cmd/i2s_selftest`)

The I2S input reads DOUT (GPIO6) back inside the chip; every received frame
is compared with the test signal sent. Nothing was connected to D3–D5.

| Configuration | Result | Silent frames before the signal | Frames matched | Mismatched | `queue_overflows` | Loop allocations |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 48 kHz, 128 frames | OK | 512 | 143,488 | 0 | 0 | 0 |
| 48 kHz, 64 frames | OK | 256 | 143,744 | 0 | 0 | 0 |
| 44.1 kHz, 128 frames | OK | 512 | 131,968 | 0 | 0 | 0 |
| 22.05 kHz, 256 frames | OK | 1,024 | 65,024 | 0 | 0 | 0 |
| 48 kHz, 1023 frames | OK | 4,092 | 140,151 | 0 | 0 | 0 |

The log ends with `loopback check: OK` and `MoonBit exited: 0`. The silent
lead is always 4 blocks, the default DMA ring size; that the first written
block waits behind 4 silent buffers queued at start is an inference.

What this shows: 16-bit samples, channel order and block sequence survive
the MoonBit → C → DMA → I2S path bit for bit at these rates, with no lost or
repeated block over 3 s each. What it does not: the pin-level timing an
external receiver sees, and the amplifier.

## Closing the monitor during playback (`cmd/audio_tone`)

Port open for 6 s, closed for 15 s, open for 6 s, closed for 60 s, open for
6 s, opening and closing with DTR and RTS low (no reset). Every window
received before and after showed `queue_overflows=0` and
`total_queue_overflows=0` (window 92 after 87 s), `written=375 sent=375`
and unchanged `format_us`/`print_us`. Reports from the closed periods were
lost; no `[console: … dropped]` line appeared, so the console task's writes
were discarded below the stream buffer.

## Stack

`stack_unused` (main task, 8 KB) stayed at 7,076 bytes through
`audio_tone` and 7,084 bytes through the demo: playback uses about 1.1 KB.

## One hour of `examples/moondsp/demo`

3,630 one-second windows (60.5 min) received without a gap. Every window:
`queue_overflows=0`, `total_queue_overflows=0` at the end, `timeouts=0`,
`written=375 sent=375`, `loop_allocs=0`, `stack_unused=7084`, `free=365420`.
`min_free` settled at 364,612 bytes after 101 s and MoonBit's peak at 8,092
bytes, with 7,368 bytes live throughout. Work p99 at most 1,791 µs, max
3,127 µs; 2,948 blocks over the 2,667 µs block time in the hour, about one
per window (the report block: `format_us` up to 1,230, `print_us` up to
218), none of them an underflow. No reset, panic or dropped console line.

## Error states (`cmd/i2s_selftest`)

Each call raised the expected error; the log line shows what it raised.

| Call | Raised |
| --- | --- |
| `start` on a `Stopped` already started | `WrongState(Start)` |
| `close` on that `Stopped` while running | `WrongState(Close)` |
| `write` of a 64-frame block to a 128-frame channel | `BlockSize(expected=128, actual=64)` |
| `read_loopback` on a channel opened without loopback | `WrongState(Read)` |
| `open` of port 0 while it is open | `Driver(Open, 0x105)` (`ESP_ERR_NOT_FOUND`; ESP-IDF also logs `no available channel found`) |
| `write`, `stop` on a `Running` already stopped | `WrongState(Write)`, `WrongState(Stop)` |
| `close`, `start` on a closed `Stopped` | `WrongState(Close)`, `WrongState(Start)` |

A running channel dropped without `stop` or `close` was released by its
finalizer: opening port 0 again succeeded.

## Pin clocks (`cmd/i2s_selftest`)

The pulse counter (PCNT) counted rising edges on the BCLK and WS pins for
2 s while the channel ran:

| Rate | WS, Hz | BCLK, Hz | Error from BCLK | BCLK edges per WS edge |
| --- | ---: | ---: | ---: | ---: |
| 48,000 | 48,000 | 1,536,003 | +2.1 ppm | 32.0001 |
| 44,100 | 44,100 | 1,411,203 | +2.2 ppm | 32.0001 |
| 22,050 | 22,050 | 705,601 | +1.7 ppm | 32.0006 |

The same +2 ppm at every rate suggests the measurement (the counters and
the timer are read a few microseconds apart), not the dividers. Both the
I2S clock and `esp_timer` come from the board's crystal, so its own error is
not measured. `i2s self-test: OK`, 6,108 bytes of main stack unused.
