# Architecture

How a MoonBit program becomes ESP32-S3 firmware, and what that design implies.

## Layout

```text
cmd/hello, cmd/blink     MoonBit executable packages (one firmware each)
cmd/audio_tone           440 Hz table tone through the MAX98357A
cmd/i2s_selftest         board self-test: loopback, error states, pin clocks
time/                    Duration and Instant (pure, host-tested)
esp/                     MoonBit bindings to ESP-IDF
  esp.mbt                  OutputPin, InputPin, now, sleep, random, HeapInfo, EspError
  esp_idf.c                their ESP-IDF implementation (compiled into the firmware)
  host_stub.c              host definitions, so `moon build`/`moon test` link; they abort if called
pcm/                     16-bit stereo and mono blocks, loudness, Double/Float to PCM conversion (pure, host-tested)
runtime/                 MoonBit runtime allocator statistics (AllocationStats, allocation_count)
i2s/                     I2S: Output, Loopback, Input (mono microphone), their configurations, DmaCounters
  esp_idf.c                ESP-IDF std-mode I2S channel (C); host_stub.c for the host
perf/                    LatencyTracker: mean, max, percentiles, budget overruns, allocation-free
audiobench/              measured audio streaming: runs the program's steps, reports once a second
edges/                   rising edges on a GPIO, counted by PCNT
button/                  a debounced push button
conversation/            push-to-talk conversation as a state machine (pure, host-tested)
live_api/                Gemini Live API session: send voice, take events
  native/live_session.c    WebSocket, ESP-IDF tasks and ring buffers
  native/live_protocol.c   messages, and whose turn it is, in plain C, host-tested
wifi/                    Wi-Fi station
loopcheck/               test signal and checker for I2S loopback (pure, host-tested)
board/                   how the board is wired: UserLed, pins of amplifier, microphone and button
selftest/                pure MoonBit computations + REFERENCE_REPORT, tested on the host
examples/live_voice/     push-to-talk conversation: microphone, button, amplifier, Live API
examples/moondsp/        separate module using moondsp (tone/, demo/, bench/)
third_party/moondsp      git submodule, used only by examples/moondsp
components/              reusable ESP-IDF components (loaded via EXTRA_COMPONENT_DIRS)
  moonbit/                 the MoonBit runtime as an ESP-IDF component
    project_include.cmake    finds moon, MOONBIT_C_OPTIONS, moonbit_add_program()
    generate_c.cmake         runs `moon build`, copies the generated C into the build directory
    moonbit_port.c           moonbit_runtime_init, moonbit_rt_get_random, moonbit_panic, moonbit_println, moonbit_eprintln
    moonbit_alloc.c          counting malloc/free for MoonBit objects
  moonbit_esp32s3/         CMakeLists.txt for ESP-IDF C bindings (sources live in esp/, i2s/, edges/)
  optional/moonbit_esp32s3_net/  the same for live_api/ and wifi/, with esp_websocket_client from the registry;
                           only in programs whose firmware.cmake asks for it
firmware/                ESP-IDF project
  CMakeLists.txt           pins ESP-IDF 5.4.1, adds components/ via EXTRA_COMPONENT_DIRS, selects MOONBIT_PROGRAM
  sdkconfig.defaults       the whole configuration (sdkconfig lives in the build directory)
  sdkconfig.qemu           overlay for QEMU: UART0 console
  main/app_main.c          app_main -> MoonBit's generated C main()
justfile                 doctor, build, size, test, qemu, clean, flash, monitor
.github/workflows/ci.yml host tests; firmware build and QEMU run in espressif/idf:v5.4.1
docs/                    this documentation; hardware-validation/ holds dated board and QEMU records
```

All build output goes to `_build/` (gitignored): MoonBit's own `_build/native`,
firmware in `_build/esp/<program>`, QEMU builds in `_build/qemu/<program>`.

## How the pieces fit

```mermaid
flowchart LR
  mbt[cmd/program + esp + selftest] -->|moon build --target native --release| genc[_build/.../program.c]
  genc --> main[component main]
  app[app_main.c] --> main
  esp_idf[esp, i2s, edges / esp_idf.c] --> bindings[component moonbit_esp32s3]
  rt[$MOON_HOME/lib/runtime/runtime.c] --> moonbit[component moonbit]
  port[moonbit_port.c] --> moonbit
  main --> elf[moonbit_esp32s3.elf / .bin]
  bindings --> elf
  moonbit --> elf
  idf[ESP-IDF components] --> elf
```

- **Entry point.** moonc emits the whole program as one C file ending in
  `int main(int argc, char **argv)`, which calls `moonbit_runtime_init`, then
  `moonbit_init` (layout table, hash seed via `moonbit_rt_get_random`), runs
  MoonBit `main`, calls `moonbit_flush_cycles` and returns 0. ESP-IDF defines
  no `main`, so `app_main` calls it directly; the generated C is never edited.
  When MoonBit `main` returns, `app_main` prints the status and the unused main
  task stack, and the main task ends.
- **Runtime.** `runtime.c` and `utf.c` (core's UTF-8 conversions) from the
  installed toolchain compile unchanged. The
  host runtime's `env.c`/`backtrace.c` need argv, `getentropy` and
  libbacktrace; `moonbit_port.c` replaces exactly the five functions a firmware
  link needed: `moonbit_runtime_init`, `moonbit_rt_get_random`
  (`esp_fill_random`), `moonbit_panic` (`esp_system_abort`), `moonbit_println`
  and `moonbit_eprintln` (UTF-16 to UTF-8, unpaired surrogates become U+FFFD).
  The only other undefined symbol in the first link was
  `moonbit_rt_get_random`; adding it gave a clean link.
- **Allocator.** `MOONBIT_ALLOCATOR` stays at the header default,
  `MOONBIT_ALLOCATOR_SYSTEM`: MoonBit objects come from ESP-IDF's heap via
  newlib `malloc`/`free`. `MOONBIT_TRIAL_DELETION` stays 0 (no cycle collector).
  The generated C and `runtime.c` are compiled with `-Dmalloc=moonbit_esp32s3_malloc
  -Dfree=moonbit_esp32s3_free` (`MOONBIT_C_DEFINITIONS`), so
  `moonbit_alloc.c` counts MoonBit's allocations and live bytes
  (`heap_caps_get_allocated_size`) without touching either file; ESP-IDF and
  hand-written C allocate uncounted. `@runtime.allocation_count()` lets a loop
  check that it allocates nothing.
- **Flags.** `moon build --dry-run` shows that moon compiles MoonBit C with
  `-fwrapv -fno-strict-aliasing -ffp-contract=off -O2`. The generated C and
  `runtime.c` get the first three (`MOONBIT_C_OPTIONS`);
  `CONFIG_COMPILER_OPTIMIZATION_PERF` gives the firmware `-O2`. The generated C
  also gets `-w`: under ESP-IDF's `-Wall -Wextra -Werror` it fails on
  `-Wmissing-braces` in string literals, and its warnings are not ours to fix.
  `runtime.c` and the hand-written C compile warning-free under `-Werror`.
- **`MOONBIT_NEW_NATIVE`.** With moon 0.1.20261117, `moon build --dry-run`
  prints identical commands with `MOONBIT_NEW_NATIVE` unset, `0` or `1`, and
  the generated C is byte-identical; the build does not set it.
- **Generation.** `generate_c.cmake` is Sapling's `generate_moonbit_c.cmake`
  unchanged in behaviour (it now fails with a message when moon reports no
  executable). It runs on every build; moon skips unchanged work and the copy
  only touches the C file when its content changed.
- **Console.** `CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG`: the board's USB-C port is
  the chip's USB-Serial/JTAG, which Windows shows as a COM port. `println`
  does not write to it directly: it queues the UTF-8 line in an 8 KB FreeRTOS
  stream buffer, and a task on the second core (`moonbit_console`) writes the
  buffer to stdout. Writing directly waits for the console's 64-byte FIFO,
  and ESP-IDF's driverless path waits up to 50 ms for a host that stopped
  reading before it starts dropping output, a stall the audio loop could not
  absorb. Queued, closing the monitor for 15 s and 60 s during playback
  caused no underflow. Printing a 400-byte report directly added
  0.3 to 1.1 ms on the board; queued, it takes 0.15 ms at 240 MHz. A line that does not fit is dropped whole and the
  console task prints `[console: N bytes dropped]`. `eprintln` (used by
  `abort`), `moonbit_panic` and `app_main` after MoonBit returns wait up to
  500 ms for the queue to drain, so output before an error is neither lost
  nor reordered. ESP-IDF's interrupt-driven USB-Serial/JTAG driver was tried
  first and made a report slower (5 ms instead of 1.6 ms): its VFS layer
  sends one byte per ring-buffer call.
- **Ticks.** `CONFIG_FREERTOS_HZ=1000`, so `@esp.sleep` passes milliseconds to
  `vTaskDelay`; `esp_idf.c` fails to compile if the tick is anything else. With the ESP-IDF
  default of 100 Hz, delays under 10 ms would round down to zero.
- **Clock.** `CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ_240=y` instead of ESP-IDF's
  160 MHz: every measured DSP cost dropped by the clock ratio (1.5×), which
  took moondsp's 48 kHz demo from 93% to 62% of its block time.
- **Stack.** `CONFIG_ESP_MAIN_TASK_STACK_SIZE=8192`; `cmd/hello` leaves
  7076 bytes unused on the board, so it uses about 1.1 KB.

## Audio output

```mermaid
flowchart LR
  fill[MoonBit: fill StereoBlock] --> write["Output::write (MoonBit)"]
  write -->|i2s_channel_write: copy| dma[ESP-IDF DMA buffers]
  dma --> i2s[I2S0 TX] --> amp[MAX98357A]
  isr[C callbacks in ISR: on_sent, on_send_q_ovf] -.counts.-> stats[DmaCounters]
```

- **Packages.** `pcm` knows 16-bit samples and nothing about hardware;
  `i2s` knows clocks, pins and DMA and nothing about music; `perf` and
  `audiobench` measure; DSP lives in the program (moondsp in
  `examples/moondsp`). This module does not depend on moondsp.
- **API.** `@i2s.OutputConfig(sample_rate~, block_frames~, pins~, port?, dma_blocks?)`
  validates (`ConfigError`); `Output::open(config)` starts a channel,
  `write(block)` blocks until the block is copied, and `close()` stops and
  releases it. `close` cannot fail and may be called twice, so the line after
  `open` is `defer output.close()`, and functions keep their error type.
  Driver failures are `ChannelError::DriverError(operation~, error~ : @esp.EspError)`;
  a mistake in the program, such as a handle used after `close` or a block of
  another size, stops it with a message. A channel
  garbage-collected while open is released by its finalizer.
  `Loopback::open(config)` adds an internal RX channel reading DOUT back via
  `read(into~)`, for `cmd/i2s_selftest`.
- **Format.** Philips I2S, 16-bit, stereo, interleaved L/R
  (`I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG`), BCLK = 32 × sample rate, no MCLK
  output; ESP-IDF's new `driver/i2s_std.h` only.
- **Ownership.** `i2s_channel_write` copies the block into ESP-IDF's DMA
  buffers, so DMA never reads MoonBit memory: blocks are ordinary MoonBit
  arrays, reusable as soon as `write` returns, and need not be DMA-capable.
  One DMA buffer holds one block (`dma_frame_num = block_frames`,
  `dma_desc_num = dma_blocks`, 4 by default): latency is
  `dma_blocks × block_frames / sample_rate`, 10.7 ms at 48 kHz/128.
- **Underflow.** With `auto_clear_after_cb` a buffer that was sent and not
  refilled plays as silence. `on_sent` counts DMA buffers sent and
  `on_send_q_ovf` counts sends with no fresh buffer queued; both callbacks run
  in the ISR, are C and only increment counters. `DmaCounters` reports them as monotonic counters (`blocks_sent`, `underflows`),
  while write durations are measured with `perf.LatencyTracker`.
- **No MoonBit in callbacks.** MoonBit runs only in the main task; the
  playback loop blocks in `write` while DMA is busy, which is also its pacing.
- **QEMU** has no I2S device on the ESP32-S3: `just qemu audio_tone` hangs
  after opening the channel. The audio programs are built in CI and run only
  on the board.

Measurements and their meaning are in [audio.md](audio.md).

## Audio input

`@i2s.Input` is a separate RX-only channel, by default on port 1, so its clocks
are independent of an `Output` on port 0. Samples are 16-bit mono, but slots are
32 bits wide: 24-bit microphones such as the INMP441 need 64 BCLK per frame, and
the hardware keeps each slot's upper 16 bits. `read` fills a
`@pcm.MonoBlock` or raises, like every read and write here; `skip_to_now` drops
what was recorded and not read. Unlike `Output`, an input nobody reads
loses its oldest audio, so it is always up to date.

## Live API conversation

```mermaid
flowchart LR
  mic[I2S1 RX] --> loop[MoonBit main task, core 1: conversation]
  button --> loop
  loop --> amp[I2S0 TX]
  loop -->|user's voice| sender[sender task, core 0]
  sender --> client[esp_websocket_client task, core 0]
  client -->|reply and events| loop
```

- **Decisions are pure.** `phase.on(event)` (`@conversation`) returns the next
  phase and the actions; the program performs them. Half duplex follows from one rule:
  the user's voice is recorded and sent exactly while `Listening`.
- **One owner per question.** `live_api` knows whose turn it is on the wire, in
  one record under one lock (`live_turns_t`): it refuses voice outside a turn,
  and what the user interrupted never leaves it. `@conversation` knows only the
  phase. If a turn cannot start, nothing changes: a reply goes on, and nothing is
  started later or implicitly. The session's events (`@conversation.SessionEvent`) are the
  conversation's port; `live_api` depends on it, not the other way round.
- **No MoonBit in callbacks.** The client's callback parses messages as they
  arrive, decoding Base64 in place, and puts whole 20 ms blocks and events in one
  ring buffer, in order. MoonBit polls it.
- **Backpressure.** Replies arrive faster than they play. A full ring stops the
  callback, and TCP makes the server wait.
- **Interruption.** Seconds of audio may be queued when the user interrupts.
  Each item carries the number of interruptions before it; the next one makes
  everything queued stale without touching the ring. The end of the session does
  not: what the server has said is heard to the end, then `Closed` follows. The server replies only after the user's turn, so what arrives
  during it is an old reply too. The rest of an old reply is dropped until the
  server confirms with `interrupted` or its turn end (`live_turns_t`).
  One case cannot be told apart: a reply interrupted before any of it arrived,
  whose first audio comes after the user's next turn has already ended. It is
  heard until the server's `interrupted`, right behind it, arrives.
- **No token in the log.** ESP-IDF's WebSocket transport and client print the
  URI in some errors; `live_session.c` silences both and logs the client's error
  events, which do not contain it. That needs log levels per tag, ESP-IDF's
  default; without them `live_session.c` does not compile.
- **Turns are explicit.** The setup turns automatic voice detection off;
  `activityStart` and `activityEnd` follow the button. The Live API has no cancel
  message: `activityStart` is what interrupts a reply.

## Constraints

- **One MoonBit task.** The runtime's reference counts are not atomic. MoonBit
  code must run in a single FreeRTOS task and never in an ISR or a driver
  callback; C must hand data to it (queues, ring buffers). The I2S output
  follows this: DMA and its callbacks stay in C, and MoonBit pushes blocks
  from the main task.
- **Optional ESP-IDF components.** `<program>/firmware.cmake`, if present, adds
  components and sdkconfig defaults for that program. A component's Kconfig
  options exist only while it is in the build: `CONFIG_SPIRAM=y` without
  `esp_psram` in `COMPONENTS` is ignored with a warning.
- **C glue of dependency packages.** moon compiles a package's
  `native-stub` C only for the host. This module's own `esp_idf.c` files
  (`edges`, `esp`, `i2s`) are packaged in
  `components/moonbit_esp32s3/CMakeLists.txt`, and `firmware/CMakeLists.txt`
  loads `components/` via `EXTRA_COMPONENT_DIRS`. Downstream ESP-IDF projects
  that reuse `components/` still need an `app_main` calling C `main(0, NULL)`
  and `moonbit_add_program`, `CONFIG_FREERTOS_HZ=1000` (required by the
  `_Static_assert` in `esp/esp_idf.c`), an 8192-byte main task stack, and at
  most one `moonbit_add_program` per project (`moonbit_generate_c` is a global
  CMake target). External-project reuse is not yet tested in CI. Firmware
  importing ESP-bound packages from another third-party module also needs that
  module's ESP-IDF C as an ESP-IDF component or listed by hand;
  `examples/moondsp` avoids it because moondsp is pure MoonBit.
- **Double is software floating point.** The ESP32-S3 FPU is single
  precision. The same degree-9 polynomial sine costs 7.3 µs per sample in
  `Double` and 0.48 µs in `Float` at 240 MHz (15×); moondsp's `Double`
  oscillator, through libm `sin`, costs 10.8 µs per sample, half of the
  20.8 µs a 48 kHz sample allows. Converting a `Double` sample to 16-bit
  costs 1.6 µs per stereo frame, a `Float` one 0.35 µs.
- **core's `@math.sinf` allocates.** Its argument reduction returns a tuple,
  one MoonBit allocation per call (moonc v0.10.21): 48,000 allocations per
  second for one 48 kHz voice.
- **`-ffp-contract=off` matters on this chip.** The S3 FPU has fused
  multiply-add; without the flag GCC may fuse `y + c * (x - y)` and `Float`
  results would differ from the host. `selftest.one_pole_step` and
  `REFERENCE_REPORT` check this on every run of `cmd/hello`.
- **Panic reboots.** The default `CONFIG_ESP_SYSTEM_PANIC` prints a backtrace
  and reboots, so a MoonBit `abort` at startup becomes a reboot loop.
- **`esp_random` without RF is pseudo-random** (ESP-IDF documentation). It seeds
  MoonBit's hash tables, which is enough; it is not a key source.
- **Lost console output.** The console task writes to the USB-Serial/JTAG FIFO
  through ESP-IDF's default (driverless) path, which drops output while no
  host reads it; the first line of a capture can be a leftover from the
  previous run. On the board, monitors with COM5 open also received nothing
  for 10 to 16 s three times in about 19 minutes of logging (none in one
  unbroken 11-minute capture), while the board kept running; in one of them
  `uptime_ms` gained 5 ms, consistent with a write timing out on the board.
  The cause is not known.
