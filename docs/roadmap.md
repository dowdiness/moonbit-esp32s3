# Roadmap

What has not been verified yet, and how this project relates to Sapling.

## Not yet verified

- **PSRAM.** The 8 MB PSRAM is detected by esptool (`Embedded PSRAM 8MB
  (AP_3v3)`) but not enabled (`CONFIG_SPIRAM` is off). With
  `CONFIG_SPIRAM_USE_MALLOC`, newlib `malloc`, and so MoonBit objects, could
  land in PSRAM; whether that is acceptable for audio buffers (cache misses,
  DMA capability) is open.
- **Sound.** I2S output, moondsp and their timing are measured on the board
  ([record](hardware-validation/xiao-esp32s3-2026-12-05-audio.md)) but no
  amplifier was connected: listening tests per [audio.md](audio.md) are next.
- **DSP headroom.** moondsp is `Double` throughout, and `Double` is software
  on this chip: one sine voice takes 60% of a 48 kHz block at 240 MHz.
  Options, each needing measurement first: a `Float` path in moondsp for the
  hot oscillators (the same polynomial sine is 15× faster in `Float`);
  table or polynomial sines instead of libm `sin`; control-rate modulation
  (the demo's LFO already is); 32 kHz or lower rates. A fix in core's
  `@math.sinf`, which allocates on every call, would make `Float` libm sines
  usable.
- **Unplugging USB during playback.** Closing the monitor is covered;
  removing the cable powers the board off, so a battery-powered setup would
  be needed to test it.
- **Wi-Fi alongside MoonBit**: not attempted. Wi-Fi runs its own tasks; MoonBit
  stays in the main task (see "One MoonBit task" in
  [Constraints](architecture.md#constraints)).
- **Sapling on the board**: only on QEMU, without GPIO.
- **Panic behaviour on the board.**

## Sapling integration

Sapling's core (`Event -> State -> Action`, `src/core`) already runs unchanged on
the emulated S3 ([validation record](hardware-validation/xiao-esp32s3-2026-12-04.md#qemu-emulated-esp32-s3-not-hardware)).
The open question is where the ESP-IDF side lives.

| Option | Responsibilities | Dependencies | Reuse | Maintenance |
| --- | --- | --- | --- | --- |
| 1. ESP32-S3 example/backend inside Sapling (like `pico2h_common`) | Sapling owns an ESP-IDF project, runtime port, bindings | Sapling CI and docs gain ESP-IDF 5.4.1, Xtensa GCC, QEMU | only Sapling apps | ESP-IDF upgrades land in Sapling; second platform build system beside Pico SDK |
| 2. Separate ESP32 MoonBit package (this repo grown into it) | runtime component, codegen, bindings, board config; apps import it | apps depend on it (moon) and point ESP-IDF at `components/` (`EXTRA_COMPONENT_DIRS`) | any MoonBit firmware, Sapling or not | one place for ESP-IDF knowledge; needs a convention for the ESP-IDF C of imported packages ([Constraints](architecture.md#constraints)) |
| 3. Improve `moonbit-community/moonbit-esp32` | upstream bindings plus build | its `build.py` hardcodes ESP32-C3 RISC-V include paths and `-march=rv32imc`, and compiles the MoonBit library outside ESP-IDF's CMake | wide | rewrite its build to work on Xtensa; upstream review cadence; useful later as a source of bindings (ledc, spi, lcd) |
| 4. Keep moonbit-esp32s3 as a separate verification project | prove PSRAM, I2S, moondsp, Wi-Fi first | none on Sapling | low until it settles | lowest now |

Recommendation: **4 now, growing into 2**. The runtime port, code generation
and bindings are platform infrastructure with no Sapling-specific part: Sapling's
`pico2h_common` already shows the port is per platform (under 100 lines each) and
the generation script is identical. Keeping them here keeps ESP-IDF out of
Sapling's core and CI. Once I2S and moondsp work here, a Sapling ESP32-S3
example (a thin shell like `button_led_pico2h_backend`, translating
`Action`s to `@esp` calls) can depend on this module and point ESP-IDF at
`components/` (`moonbit` and `moonbit_esp32s3`) via `EXTRA_COMPONENT_DIRS`.
External-project reuse still needs a CI build test, and third-party modules
with their own ESP-IDF C still need a discovery convention. moonbit-esp32 stays
a source of binding ideas rather than the base.
