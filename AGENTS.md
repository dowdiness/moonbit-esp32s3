# Project Agents.md Guide

This is a [MoonBit](https://docs.moonbitlang.com) project.

You can browse and install extra skills here:
<https://github.com/moonbitlang/skills>

## Project Structure

- MoonBit packages are organized per directory; each directory contains a
  `moon.pkg` file listing its dependencies. Each package has its files and
  blackbox test files (ending in `_test.mbt`) and whitebox test files (ending in
  `_wbtest.mbt`).

- In the toplevel directory, there is a `moon.mod` file listing module
  metadata.

## Coding convention

- MoonBit code is organized in block style, each block is separated by `///|`,
  the order of each block is irrelevant. In some refactorings, you can process
  block by block independently.

- Try to keep deprecated blocks in file called `deprecated.mbt` in each
  directory.

## Tooling

- `moon fmt` is used to format your code properly.

- `moon ide` provides project navigation helpers like `peek-def`, `outline`, and
  `find-references`. See $moonbit-agent-guide for details.

- `moon info` is used to update the generated interface of the package, each
  package has a generated interface file `.mbti`, it is a brief formal
  description of the package. If nothing in `.mbti` changes, this means your
  change does not bring the visible changes to the external package users, it is
  typically a safe refactoring.

- In the last step, run `moon info && moon fmt` to update the interface and
  format the code. Check the diffs of `.mbti` file to see if the changes are
  expected.

- Run `moon test` to check tests pass. MoonBit supports snapshot testing; when
  changes affect outputs, run `moon test --update` to refresh snapshots.

- Prefer `assert_eq` or `assert_true(pattern is Pattern(...))` for results that
  are stable or very unlikely to change. For snapshot tests that record
  structured debugging output, derive `Debug` and use `debug_inspect`, rather
  than deriving `Show` for debugging. For solid, well-defined results (e.g.
  scientific computations), prefer assertion tests. You can use
  `moon coverage analyze > uncovered.log` to see which parts of your code are
  not covered by tests.

## This project

- MoonBit firmware for the Seeed Studio XIAO ESP32-S3 on ESP-IDF v5.4.1. Read
  `docs/architecture.md` before changing the build or runtime.

- Build and test through `just`, from a shell where ESP-IDF's `export.sh` has
  been sourced: `just doctor`, `just test` (host tests, then `cmd/hello` in
  QEMU), `just build <program>`. Firmware never builds with plain
  `moon build`; `firmware/` compiles moon's generated C into it.

- Never edit generated C or patch the toolchain's `runtime.c`. OS-dependent
  runtime functions go in `components/moonbit/moonbit_port.c`, and only
  when a firmware link needs them.

- ESP-IDF calls are bound in `esp/`: `esp.mbt` declares them,
  `esp_idf.c` implements them for the chip, and `host_stub.c` defines them for
  host links (aborting if called). A new binding needs all three; new C files
  for the firmware are listed in `components/moonbit_esp32s3/CMakeLists.txt`,
  and any ESP-IDF component whose C functions are bound directly via
  `extern "c"` in MoonBit must be listed in `REQUIRES` there.

- Bindings that need Wi-Fi, TLS or a registry component (`live_api/`, `wifi/`) are
  listed in `components/optional/moonbit_esp32s3_net/CMakeLists.txt` instead, so
  other firmware does not carry them. A program opts in with a
  `firmware.cmake` next to its `main.mbt` (see `examples/live_voice`).

- Never put API keys, tokens or Wi-Fi passwords in the repository; they are
  `just menuconfig` settings kept in `_build/`.

- Durations and points in time are `@time.Duration` and `@time.Instant`; plain
  numbers of milliseconds or microseconds appear only at the C boundary.
  Whatever must be closed has a `close` that cannot fail (C logs what goes wrong)
  and does nothing the second time, so that `defer x.close()` keeps error types.

- Errors are what a correct program can meet. A mistake in the program (use after
  `close`, a block of the wrong size, a negative wait) is an `abort` with a message,
  in MoonBit, before it reaches C.

- MoonBit code runs in one FreeRTOS task (the main task): the runtime's
  reference counts are not atomic. Never call into MoonBit from an ISR, a
  driver callback or another task.

- If `selftest` results change, `REFERENCE_REPORT` must not be updated to
  match without understanding why: it is the check that the firmware computes
  what the host computes.

- Record board runs in a new file under `docs/hardware-validation/`, with
  `just doctor` output. Never record a board check as passed unless it was run
  on a board.
