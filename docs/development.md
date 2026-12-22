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

The moondsp examples need the moondsp submodule:

```sh
git submodule update --init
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
just build [program]              # firmware in _build/esp/<program>
just menuconfig [program]         # its settings, kept in its build directory
just size [program]               # memory use by region
just test                         # moon test, then cmd/hello in QEMU with its checks
just qemu [program]               # run in QEMU until Ctrl-C
just clean                        # rm -rf _build
just flash [program] [port]       # COM*: Windows esptool; otherwise idf.py flash (uses ESPPORT if set)
just monitor [port]               # serial monitor on PORT or ESPPORT (exit: Ctrl-])
```

`program` is a package under `cmd/` (`hello`, `blink`, `audio_tone`) or a
path with a `/` (`examples/moondsp/demo`, `examples/moondsp/bench`). The
default is `blink`. Build directories and flash directories use the path with
`/` replaced by `-`, as in `_build/esp/examples-moondsp-demo`.

For `COM*` ports (WSL2), `just flash` stages `flash_args`, `flasher_args.json` and
the listed image files into `%USERPROFILE%\esp32-flash\<program>` (or
`$ESP32_FLASH_DIR/<program>` when set), reads the chip and reset modes from
`flasher_args.json`, and runs Windows `esptool`. Set `ESPPORT` (for example
`export ESPPORT=COM5` on WSL2 or `export ESPPORT=/dev/ttyACM0` on Linux) or pass
the port argument to `just flash` and `just monitor`.

Only one program can hold the COM port: close miniterm (or any monitor) before
`just flash`, otherwise esptool fails to open the port and nothing is written.

A build directory keeps the `sdkconfig` it was configured with. After changing
`firmware/sdkconfig.defaults` or `sdkconfig.qemu`, delete
`_build/esp/*/sdkconfig` and `_build/qemu/*/sdkconfig` (or `just clean`).

## The moondsp examples

`examples/moondsp` is a separate module, so this module does not depend on
moondsp. Its `moon.work` joins it with this module and the moondsp submodule
at `third_party/moondsp`; run `moon check` and `moon test` inside
`examples/moondsp` (`moon test` there also runs moondsp's own tests). Its
programs reuse this module's firmware: `just build examples/moondsp/demo`
generates C for that package and links it with the same ESP-IDF glue.

## Flashing by hand from Windows

In WSL, build `blink` and copy the files listed in `flash_args` to Windows:

```sh
just build blink
dest=/mnt/c/Users/<you>/esp32-flash/blink
mkdir -p "$dest"
(cd _build/esp/blink && cp --parents flash_args $(tail -n +2 flash_args | cut -d' ' -f2) "$dest/")
```

Then in PowerShell:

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

- **MoonBit on the host:** `moon check` and `moon test` here and in
  `examples/moondsp`. Run `moon info && moon fmt` locally before committing:
  CI's MoonBit version is not pinned, so a diff there would compare
  toolchains, not code.
- **Firmware and QEMU** in the `espressif/idf:v5.4.1` container: `just doctor`,
  `just build` for every program under `cmd/` and `examples/`, `just size blink`,
  `just qemu-check`. QEMU's ESP32-S3 has no I2S device, so the audio programs
  are built but not run there.

The MoonBit installer always installs the latest release, so CI can break when
MoonBit changes; both jobs print `moon version --all`.
`selftest.REFERENCE_REPORT` makes such a change visible as a failed test rather
than different firmware behaviour.
