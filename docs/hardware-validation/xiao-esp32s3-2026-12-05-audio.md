# XIAO ESP32-S3 audio validation, 2026-12-05

I2S output, moondsp and real-time measurements on the XIAO ESP32-S3 Sense of
the [first record](xiao-esp32s3-2026-12-04.md) (COM5), same toolchain. All
runs below had **no amplifier or speaker connected**: they show that the
ESP32-S3 side produces I2S on time, not what it sounds like. Listening tests
are in [Not yet verified](#not-yet-verified).

## Status by level

| Item | Host tests | Cross-compiled | QEMU | Board (no amp) | Board with MAX98357A |
| --- | --- | --- | --- | --- | --- |
| `pcm` conversion and blocks | pass (properties) | yes | — | used by every run | not yet |
| `i2s` configuration | pass (properties) | yes | — | yes | not yet |
| `i2s` open/start/write/stop/close | host stub only | yes | no I2S device | `bench`: 35 open/start/stop/close cycles, no error | not yet |
| `perf`, `playback` | pass (properties) | yes | — | yes | — |
| `cmd/audio_tone` | — | yes | hangs after open (no I2S) | 60 s, no underflow | not yet |
| `examples/moondsp/demo` | whole loop rendered, finite, below full scale | yes | — | 10 min, no underflow | not yet |
| `examples/moondsp/bench` | — | yes | — | 3 runs (160 MHz, 160 MHz after fixes, 240 MHz) | — |
| `cmd/hello` after the console and clock changes | pass | yes | pass (`just test`) | see below | — |

## Underflow evidence

ESP-IDF counts a DMA send with no new buffer queued (`on_send_q_ovf`,
reported as `queue_overflows`); `sent` above `written` in a window means the
DMA played blocks the program did not write. Both are lower bounds on
audible dropouts. Without a speaker, a dropout ESP-IDF did not count (a block
written but late within its buffer) cannot be excluded.

## Measurement fixes found by measuring

1. **The report stalled the loop.** At 160 MHz the once-a-second report held
   the MoonBit task for 2.4 to 11.8 ms. With 64-frame blocks (5.3 ms ring)
   that underflowed every second: 20 to 24 `queue_overflows` in 5 s for
   renderers using 90% of the block or less. Splitting the report's time into
   building (`format_us`) and printing (`print_us`) showed building
   dominated: sorting up to 750 durations per stage for percentiles, slowest
   on many equal values. Percentiles now come from a log-linear histogram:
   building took 1.0 to 1.4 ms in every configuration and the 64-frame
   underflows went to 0.
2. **Printing.** `println` waited for the USB-Serial/JTAG FIFO. ESP-IDF's
   USB-Serial/JTAG driver with a 4 KB TX buffer made a 5-line report take
   5.0 ms instead of 1.6 ms (it was removed); queuing lines to a console task
   on the second core made printing 0.13 to 0.23 ms.
3. **Clock.** 160 → 240 MHz scaled every DSP cost by 1/1.5 (table below).

## `examples/moondsp/bench`, 240 MHz

5 s per row: 440 Hz into both channels at gain 0.05. `load` is the mean work
per block over the block time. Renderers: `block_sine` moondsp
`Oscillator::process` (Double, libm `sin`); `glide_sine` moondsp
`ParamSmoother` + `Oscillator::tick` per sample (the Pico 2 knob synth's DSP);
`float_sinf` core `@math.sinf`; `poly_double`/`poly_float` the same degree-9
polynomial sine in Double and Float (not moondsp, for the precision cost
alone).

| renderer | rate / frames | render µs/sample | convert µs/frame | load % | overflows | loop allocs |
|---|---|---:|---:|---:|---:|---:|
| block_sine | 48000 / 128 | 10.82 | 1.63 | 60 | 0 | 0 |
| glide_sine | 48000 / 128 | 12.41 | 1.63 | 68 | 0 | 0 |
| float_sinf | 48000 / 128 | 7.46 | 0.35 | 38 | 0 | 239,999 |
| poly_double | 48000 / 128 | 7.28 | 1.65 | 43 | 0 | 0 |
| poly_float | 48000 / 128 | 0.48 | 0.37 | 4 | 0 | 0 |
| block_sine | 48000 / 64 | 10.83 | 1.66 | 60 | 0 | 0 |
| glide_sine | 48000 / 64 | 12.42 | 1.64 | 68 | 0 | 0 |
| block_sine | 48000 / 256 | 10.81 | 1.62 | 60 | 0 | 0 |
| glide_sine | 48000 / 256 | 12.41 | 1.63 | 68 | 0 | 0 |
| block_sine | 44100 / 64 | 10.84 | 1.64 | 55 | 0 | 0 |
| block_sine | 44100 / 128 | 10.84 | 1.63 | 55 | 0 | 0 |
| block_sine | 44100 / 256 | 10.83 | 1.63 | 55 | 0 | 0 |
| glide_sine | 44100 / 128 | 12.43 | 1.63 | 62 | 0 | 0 |
| block_sine | 22050 / 256 | 10.84 | 1.63 | 28 | 0 | 0 |

All 35 rows (5 renderers × 7 configurations) had 0 overflows, 0 timeouts and
`written` equal to `sent`; `format_us` stayed between 960 and 1,046 µs and
`print_us` under 170 µs. Per-sample costs do not depend on the block size;
larger blocks only spread the per-block overhead.

### 160 MHz, before the clock change

| renderer | 48 kHz/128 load % | 48 kHz/64 overflows | 44.1 kHz/128 load % | render µs/sample |
|---|---:|---:|---:|---:|
| block_sine | 90 | 0 | 83 | 16.27 |
| glide_sine | 102 | 217 | 94 | 18.71 |
| poly_double | 65 | 0 | 59 | 10.94 |
| poly_float | 6 | 0 | 6 | 0.72 |

`glide_sine` did not keep up at 48 kHz (37 to 217 overflows per 5 s).

### Compared with the Pico 2 knob synth (Sapling)

| | Pico 2 (RP2350) | ESP32-S3 160 MHz | ESP32-S3 240 MHz |
| --- | ---: | ---: | ---: |
| block oscillator, µs/sample | 2.6 (22.05 kHz) | 16.3 | 10.8 |
| glide oscillator, µs/sample | 4.7 (48 kHz/256) | 18.7 | 12.4 |
| Double → 16-bit, µs/frame | 2.2 | 2.45 | 1.63 |

The Pico 2 numbers come from Sapling's records, measured there with its own
loop; same moondsp code, different MoonBit and compiler versions. The RP2350's
Cortex-M33 has a double-precision coprocessor; the ESP32-S3's FPU is single
precision only, which the `poly_double`/`poly_float` rows isolate (15×).

## `examples/moondsp/demo`, 48 kHz/128 frames

At 160 MHz the first version (vibrato from a per-sample sine LFO, a chord of
three sines) needed 4.6 and 7.0 ms per 2.67 ms block: 316 to 662 overflows
per second. The LFO now moves the pitch once per block and the chord uses
triangle waves:

| section | 160 MHz work µs (load) | 240 MHz work µs (load) |
| --- | ---: | ---: |
| vibrato | 2,476 (93%) | 1,648 (62%) |
| waveforms (sine, triangle, saw, square) | 2,457 → 629 | 1,634 → 418 |
| chord | 2,279 (85%) | 1,516 (57%) |
| arpeggio | 2,370 (89%) | 1,580 (59%) |

10-minute run at 240 MHz (610 windows): every window had
`queue_overflows=0`, `timeouts=0`, `written=375 sent=375`, `loop_allocs=0`;
`free` stayed at 365,420 bytes, `min_free` at 364,708 after the first
windows; MoonBit live 7,368 bytes, peak 7,996. Work p99 at most 1,727 µs, max
2,840 µs (a report block); 232 blocks over the block time, all of them report
blocks absorbed by the 10.7 ms ring. No console output was lost.

## `cmd/audio_tone`, 48 kHz/128 frames

60-second run at 240 MHz (61 windows): every window had
`queue_overflows=0`, `timeouts=0`, `written=375 sent=375`, `loop_allocs=0`
and `free=368724`. Work mean 26 µs per block (1% load: the table lookup and
conversion), max 639 µs (the report: `format_us=505`, `print_us=90`);
`write_us` mean 2,638 µs is the wait for a free DMA buffer.

At 160 MHz before the console change (8 s): the same counters, with the
report at 1.6 ms.

## `cmd/hello` at 240 MHz with the queued console

On the board: `reference check: OK`, `heap check: OK (free before=377168
after=377168)`, `MoonBit exited: 0`, 7,076 bytes of main stack unused. Its
`report` took 4,518 µs (6.4 ms at 160 MHz in the first record).

## Not yet verified

- Any sound: no MAX98357A or speaker was connected. Pitch, level, clicks,
  noise and the demo's sections need the
  [board test](../audio.md#test-on-the-board).
- Signal timing on the pins (BCLK 1.536 MHz, LRCLK 48 kHz): no logic analyzer.
- Behaviour when a monitor is closed during playback (the console's 50 ms
  wait for an absent host is inferred from the ESP-IDF source).
- Stack use during playback; PSRAM; Wi-Fi alongside audio.
