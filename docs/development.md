# Development

Setting up the tools, building, testing, flashing and CI.

## Toolchain

- ESP-IDF **v5.4.1**: `firmware/CMakeLists.txt` refuses any other version.
- MoonBit: the installer always installs the latest release, and `runtime.c`
  comes from the installed toolchain, so record `just doctor` output with any
  board report.
- The versions of every recorded run are in its file under
  [hardware-validation/](hardware-validation/).

## Setup

ESP-IDF v5.4.1 installed for the `esp32s3` target and MoonBit installed as
usual. In every shell, source `export.sh` from the ESP-IDF checkout (it sets
`IDF_PATH`, so `$IDF_PATH` is not available before it):

```sh
. ~/esp/esp-idf/export.sh   # your ESP-IDF checkout; puts idf.py and the Xtensa GCC on PATH
just doctor
```

Once, in such a shell, for `just test`:

```sh
python $IDF_PATH/tools/idf_tools.py install qemu-xtensa
```

ESP-IDF 5.4.1's `tools.json` lists `qemu-xtensa` for the `esp32` target only,
so `export.sh` does not put it on PATH when ESP-IDF was installed for
`esp32s3` alone; the justfile adds
`$IDF_TOOLS_PATH/tools/qemu-xtensa/esp_develop_9.0.0_20240606/qemu/bin`
(`IDF_TOOLS_PATH` defaults to `~/.espressif`) to PATH itself.

ESP-IDF records its install location in `~/.espressif/idf-env.json`. After
moving the ESP-IDF directory, run its `install.sh esp32s3` once; it downloads
nothing when the tools are present and registers the new path, without which
`export.sh` fails.

## Commands

```sh
just build [hello|blink]          # firmware in _build/esp/<program>
just size [hello|blink]           # memory use by region
just test                         # moon test, then cmd/hello in QEMU with its checks
just qemu [hello|blink]           # run in QEMU until Ctrl-C
just clean                        # rm -rf _build
just flash-prepare [program]      # copy images + flash_args to the Windows flash dir
just flash [program] [COM5]       # flash-prepare, then Windows esptool write-flash
just monitor [COM5]               # Windows pyserial miniterm (exit: Ctrl-])
```

The default program is `blink`. The flash directory is
`%USERPROFILE%\esp32-flash\<program>`, or `$ESP32_FLASH_DIR/<program>` when
that is set (a WSL path). `flash-prepare` copies ESP-IDF's `flash_args` and
`flasher_args.json` together with exactly the files `flash_args` lists, so
offsets and flash settings come only from ESP-IDF; `flash` reads the chip and
reset modes from `flasher_args.json`.

Only one program can hold the COM port: close miniterm (or any monitor) before
`just flash`, otherwise esptool fails to open the port and nothing is written.

## Flashing by hand from Windows

After `just flash-prepare blink`, in PowerShell:

```powershell
cd $env:USERPROFILE\esp32-flash\blink
python -m esptool --chip esp32s3 -p COM5 -b 460800 --before default-reset --after hard-reset write-flash '@flash_args'
python -m serial.tools.miniterm COM5 115200 --dtr 0 --rts 0
```

Quote `'@flash_args'`: unquoted `@` is PowerShell's splatting operator.
esptool 5.7 prints deprecation warnings for the underscore option names in
ESP-IDF 5.4.1's `flash_args` (`--flash_mode` and so on); they are accepted.

pyserial, and so miniterm, raises DTR and RTS when it opens a port unless told
otherwise, and closing a port opened that way resets the board (the USB
line-state reset esptool uses). With `--dtr 0 --rts 0`, as `just monitor`
passes, opening and closing the monitor leaves the board running.

The USB-Serial/JTAG console drops output while no terminal reads it, so to see
`cmd/hello`'s output open the monitor first and then press the board's RESET
button. A RESET press or USB replug makes COM5 disappear for a few seconds;
miniterm does not reconnect, so start it again.

## CI

`.github/workflows/ci.yml` runs on every push and pull request:

- **MoonBit on the host:** `moon check` and `moon test`. Run
  `moon info && moon fmt` locally before committing: CI's MoonBit version is
  not pinned, so a diff there would compare toolchains, not code.
- **Firmware and QEMU** in the `espressif/idf:v5.4.1` container: `just doctor`,
  `just build hello`, `just build blink`, `just size blink`, `just qemu-check`.

The MoonBit installer always installs the latest release, so CI can break when
MoonBit changes; both jobs print `moon version --all`.
`selftest.REFERENCE_REPORT` makes such a change visible as a failed test rather
than different firmware behaviour.
