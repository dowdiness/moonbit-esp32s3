# Audio output

How the XIAO ESP32-S3 plays sound through a MAX98357A I2S amplifier, how to
wire and test it, and what the playback numbers mean. Results of board runs
are in [hardware-validation/](hardware-validation/).

## Programs

| Program | Sound | Build and flash |
| --- | --- | --- |
| `cmd/audio_tone` | a steady, quiet 440 Hz sine (A4) from a table computed at startup; no DSP in the loop | `just flash audio_tone` |
| `examples/moondsp/demo` | a 16 s loop made with moondsp: 0–4 s 440 Hz with vibrato, 4–8 s a 220 Hz tone that changes waveform every second (sine, triangle, saw, square), 8–12 s an A major chord of triangle waves, 12–16 s a fast saw arpeggio with an envelope whose filter opens from dull to bright | `just flash examples/moondsp/demo` |
| `cmd/i2s_selftest` | none: checks the I2S output on the board alone (below) | `just flash i2s_selftest` |
| `examples/moondsp/bench` | 440 Hz tones, several renderers at several rates and block sizes, about 5 s each; prints `bench done` after about 3 minutes and stops | `just flash examples/moondsp/bench` |

All three run at 48 kHz with 128-frame blocks unless the bench says
otherwise, and use the same pins.

## Self-test without an amplifier

`cmd/i2s_selftest` reads its own output back inside the chip: the I2S input
on DOUT (ESP-IDF connects both when they name the same GPIO) and the pulse
counter on BCLK and WS. It checks the received samples bit for bit, the
API's error states and the clock rates, and ends with `i2s self-test: OK`.
It drives D3, D4 and D5 (GPIO4–6), not the amplifier's pins: leave those
three unconnected.

## Wiring

Unplug USB before wiring. Remove the microSD card: D8–D10 are also the Sense
board's microSD SPI pins.

```text
 XIAO ESP32-S3 (right edge, top to bottom)        MAX98357A breakout
 ┌──────────────┐
 │          5V ●├───────────────────────────────── Vin
 │         GND ●├───────────────────────────────── GND
 │         3V3 ●│ (not connected)
 │  D10 GPIO9  ●├───────────────────────────────── DIN
 │  D9  GPIO8  ●├───────────────────────────────── LRC
 │  D8  GPIO7  ●├───────────────────────────────── BCLK
 │  D7  GPIO44 ●│                                   GAIN  (not connected: 9 dB)
 └──────────────┘                                   SD    (not connected)
                                                    speaker + ──── speaker wire 1
                                                    speaker − ──── speaker wire 2
```

| XIAO pin | GPIO | MAX98357A | Signal |
| --- | --- | --- | --- |
| D8 | 7 | BCLK | bit clock, 1.536 MHz at 48 kHz |
| D9 | 8 | LRC | word select (left/right), 48 kHz |
| D10 | 9 | DIN | serial audio data |
| GND | — | GND | ground |
| 5V | — | Vin | USB 5 V |

- The pins are `@board.amplifier_pins` in `board/board.mbt`; I2S can use other
  pins by changing it.
- **Speaker:** between the two speaker terminals only. The MAX98357A drives
  them as a bridge (both terminals switch); neither terminal is ground, and
  connecting one to GND can damage the amplifier.
- **Vin** accepts 2.5–5.5 V; the data pins accept 3.3 V logic. 5 V gives
  the most output power.
- **GAIN** open is 9 dB (Adafruit breakout guide). The programs play at 5% of
  full scale, so 9 dB is quiet on a small speaker.
- **SD** sets shutdown and channel. On the Adafruit breakout a 1 MΩ resistor
  to Vin gives (left + right) / 2 at 5 V. Other modules differ: check yours.
  The programs put the same signal on both channels, so any channel setting
  plays it.
- **Speaker rating:** 4–8 Ω. At full scale and 5 V the amplifier can deliver
  about 3 W into 4 Ω and draw up to 650 mA; the programs' level is far below
  that, well within USB power.

Datasheet facts used here (MAX98357A/MAX98357B datasheet): no MCLK needed;
8–96 kHz; BCLK must be 32, 48 or 64 × LRCLK (16-bit stereo Philips I2S gives
32 ×); in I2S mode the left channel is LRCLK low. Do not stop LRCLK while
BCLK runs: ESP-IDF stops both together.

### Before plugging USB in

1. USB is unplugged and the microSD slot is empty.
2. 5V goes to Vin, GND to GND, and nothing goes to 3V3.
3. D8 → BCLK, D9 → LRC, D10 → DIN; no two wires share a breadboard row.
4. The speaker is on the speaker terminals only; neither speaker wire touches
   GND, 5V or another pin.
5. GAIN and SD are as described above for your module.
6. The speaker is not against your ear: the first test is quiet, but a wiring
   fault can make a loud pop.

## Test on the board

Set `ESPPORT` (for example `export ESPPORT=COM5`) or pass the port to
`just flash` and `just monitor`. Close any serial monitor, then:

```sh
just flash audio_tone
just monitor            # exit with Ctrl-]
```

| Step | Expect |
| --- | --- |
| 1. `audio_tone` | a quiet, steady 440 Hz tone (A4, like a tuning fork) with no clicks, crackle or gaps |
| 2. Its log | one report per second (below); `underflows=0`, `written` equal to `sent`, `loop_allocs=0` |
| 3. `examples/moondsp/demo` | the four sections in order, looping every 16 s; the waveform section gets brighter (sine → triangle → saw → square), the arpeggio's filter opens over 4 s |
| 4. Its log | as in step 2, and `render`/`convert` lines |
| 5. RESET | sound stops while held and starts again on release |
| 6. 10 minutes of the demo | no reset, `free` steady, `total_underflows` unchanged |

A report from `audio_tone` looks like this. The figures are examples, not a
recorded run; [Measurements](#measurements) has those.

```text
window 3: blocks=375 format=750us print=118us
  work mean=27us p99=25us max=913us over_budget=0
  copy mean=20us p99=21us max=24us over_budget=0
  write mean=2637us p99=2640us max=2640us over_budget=0
  dma written=375 sent=375 underflows=0 total_underflows=0
  heap free=368724 min_free=367516 stack_min_free=7076 moonbit_live=5168 moonbit_peak=6288 allocations=214 loop_allocs=0
```

## Reading a report

Everything is measured over one window, about one second of audio.

| Field | Meaning |
| --- | --- |
| `format`, `print` | building and printing the previous report; together they delay one block |
| `work` | from the end of one write to the start of the next: everything the loop does except waiting for DMA. `p99` is rounded up by at most 6.25%. `over_budget` counts blocks whose work took longer than a block plays. One such block per window is the report's; more mean the DSP does not keep up |
| `copy`, `render`, `convert`, … | the program's own steps (`@audiobench.Step`), such as DSP into a Double/Float buffer and conversion to 16-bit PCM |
| `write` | time inside `write`: waiting for a free DMA buffer, then a 512-byte copy. Waiting is idle time; the mean is the block time minus `work` when the loop keeps up. A write that finds no free buffer for twice the ring's duration raises `Timeout` and stops the program |
| `written`, `sent` | blocks written and DMA buffers sent in the window. Equal (±1) while playback keeps up; `sent` above `written` means silent blocks were played |
| `underflows` | underflowed blocks ESP-IDF detected (`on_send_q_ovf`); a lower bound. `total_underflows` counts since start, so underflows in windows whose report was lost (monitor closed) still show |
| `free`, `min_free` | bytes of ESP-IDF heap free now and at least since boot |
| `stack_min_free` | the least of the main task's 8 KB stack ever unused |
| `moonbit_live`, `moonbit_peak` | bytes of MoonBit objects alive now and at most since boot |
| `allocations`, `loop_allocs` | MoonBit allocations since boot, and those made by the window's blocks, reports excluded |

Not measured: the DAC output itself (pitch, distortion, clicks) — that is
for your ears or an instrument; underflows ESP-IDF cannot see (a buffer
refilled while it plays).

## If there is no sound

1. Is the log running? No `window` lines means the program stopped: look for
   an `I2S` error or `MoonBit panic` after reconnecting the monitor.
2. `written` and `sent` grow by about 375 per window: the ESP32-S3 side runs;
   the fault is wiring or the amplifier.
3. Vin has 5 V and GND is common (multimeter between Vin and GND).
4. BCLK, LRC and DIN are on D8, D9, D10 in that order. Swapped BCLK and LRC
   give silence or a buzz.
5. SD is not pulled to ground (shutdown below 0.16 V).
6. Try GAIN to GND (12 dB) if the tone is there but too faint.

## If there is noise or dropouts

1. Check the log first: `underflows` or `sent` above `written` in the
   same window as the noise means the program did not keep up; a clean log
   with noise points at wiring, power or the speaker.
2. A buzz or whine that does not follow the program: shorten the wires, twist
   GND with the data wires, power from a different USB port.
3. A click once a second only: the report (`format` + `print`) delays
   a block longer than the DMA ring covers; raise `dma_blocks`.
4. Distortion at higher volume: lower the program's gain or GAIN; check that
   the speaker is rated for the power.

## Measurements

From [the 2026-12-05 record](hardware-validation/xiao-esp32s3-2026-12-05-audio.md),
240 MHz, 48 kHz, no speaker connected:

| Program or renderer | Load (work / block time) | Underflows |
| --- | ---: | ---: |
| `audio_tone`, 128 frames | 1% | 0 in 60 s |
| `demo`, 128 frames, heaviest section | 62% | 0 in 10 min |
| moondsp sine (`Oscillator::process`), 64–256 frames | 60% | 0 |
| moondsp gliding sine, 64–256 frames | 68% | 0 |

One moondsp sine voice costs 10.8 µs of the 20.8 µs a 48 kHz sample lasts:
moondsp computes in `Double`, which this chip runs in software.
