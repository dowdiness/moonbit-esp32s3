# MoonBit on the Seeed Studio XIAO ESP32-S3.
#
# Run from a shell where ESP-IDF v5.4.1 is exported (`. <esp-idf checkout>/export.sh`)
# and `moon` is on PATH. PROGRAM is a package under cmd/ by name (hello, blink,
# audio_tone) or any executable package by path (examples/moondsp/demo).
# Firmware builds in _build/esp/<program>, with / in a path replaced by -.
# Set ESPPORT (for example COM5 on WSL2 or /dev/ttyACM0 on Linux) to avoid
# passing PORT to `just flash` and `just monitor`; ESP32_FLASH_DIR overrides
# the Windows staging directory (%USERPROFILE%\esp32-flash) for COM* ports.

set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

idf_version := "5.4.1"
default_port := env("ESPPORT", "")

# ESP-IDF 5.4.1's tools.json lists qemu-xtensa for esp32 only, so export.sh
# leaves it off PATH when ESP-IDF was installed for esp32s3 alone.

export PATH := env("IDF_TOOLS_PATH", home_directory() / ".espressif") / "tools/qemu-xtensa/esp_develop_9.0.0_20240606/qemu/bin:" + env("PATH")

default:
    @just --list

# Show tool versions; fail if a required tool is missing or ESP-IDF is not v5.4.1.
doctor:
    #!/usr/bin/env bash
    set -uo pipefail
    status=0
    check() { # <label> <required: 1|0> <command...>
      local label=$1 required=$2; shift 2
      if out=$("$@" 2>&1); then
        printf '%-12s %s\n' "$label" "$(head -n 1 <<<"$out")"
      elif [ "$required" = 1 ]; then
        printf '%-12s MISSING (%s)\n' "$label" "$*"; status=1
      else
        printf '%-12s not available (%s)\n' "$label" "$*"
      fi
    }
    check moon 1 moon version
    check moonc 1 moonc -v
    check esp-idf 1 idf.py --version
    check xtensa-gcc 1 xtensa-esp32s3-elf-gcc --version
    check cmake 1 cmake --version
    check ninja 1 ninja --version
    check python 1 python --version
    check qemu 0 qemu-system-xtensa --version
    check esptool 0 python -m esptool version
    if command -v powershell.exe >/dev/null 2>&1; then
      check win-esptool 0 powershell.exe -NoProfile -Command 'python -m esptool version'
    fi
    if ! idf.py --version 2>/dev/null | grep -qx 'ESP-IDF v{{ idf_version }}'; then
      echo "ESP-IDF must be v{{ idf_version }} (IDF_PATH=${IDF_PATH:-unset})"; status=1
    fi
    command -v qemu-system-xtensa >/dev/null || echo "just test needs QEMU: python \$IDF_PATH/tools/idf_tools.py install qemu-xtensa"
    exit $status

# Build firmware for PROGRAM.
build program="blink":
    idf.py -C firmware -B _build/esp/{{ replace(program, "/", "-") }} \
      -DMOONBIT_PROGRAM={{ if program =~ "/" { program } else { "cmd/" + program } }} build

# Edit PROGRAM's configuration, kept in its build directory.
menuconfig program="blink":
    idf.py -C firmware -B _build/esp/{{ replace(program, "/", "-") }} \
      -DMOONBIT_PROGRAM={{ if program =~ "/" { program } else { "cmd/" + program } }} menuconfig

# Firmware size by memory region.
size program="blink": (build program)
    idf.py -C firmware -B _build/esp/{{ replace(program, "/", "-") }} size

# Host tests, then cmd/hello on an emulated ESP32-S3 (QEMU), checked line by line.
test:
    moon test
    just qemu-check

# Run cmd/hello in QEMU and require its self-checks to pass.
qemu-check:
    #!/usr/bin/env bash
    set -euo pipefail
    build=_build/qemu/hello
    mkdir -p "$build"
    idf.py -C firmware -B "$build" -DMOONBIT_PROGRAM=cmd/hello \
      "-DSDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfig.qemu" build >"$build/idf-build.log" 2>&1 \
      || { tail -n 30 "$build/idf-build.log"; exit 1; }
    raw=$build/qemu.raw.log
    # Empty it here: the loop below may look before the background job opens it,
    # and must not find the end of the previous run.
    : >"$raw"
    setsid idf.py -C firmware -B "$build" qemu </dev/null >"$raw" 2>&1 &
    qemu=$!
    trap 'kill -- -$qemu 2>/dev/null || true' EXIT
    for _ in $(seq 120); do
      grep -qE 'MoonBit exited|MoonBit panic|abort\(\) was called|Guru Meditation' "$raw" && break
      kill -0 "$qemu" 2>/dev/null || break
      sleep 0.5
    done
    # The emulated UART ends lines with CRLF.
    log=$build/qemu.log
    tr -d '\r' <"$raw" >"$log"
    sed -n '/Starting MoonBit runtime/,/main task stack/p' "$log"
    fail() { echo "QEMU: $1; last lines of $log:"; tail -n 15 "$log"; exit 1; }
    for line in 'Hello from MoonBit on ESP32-S3!' '579' 'reference check: OK' 'MoonBit exited: 0'; do
      grep -qxF "$line" "$log" || fail "missing line: $line"
    done
    grep -q '^heap check: OK' "$log" || fail "heap check did not pass"
    echo "QEMU: cmd/hello passed"

# Run PROGRAM in QEMU until Ctrl-C. QEMU emulates neither GPIO output you can
# see nor I2S: audio programs stop at their first write.
qemu program="hello":
    idf.py -C firmware -B _build/qemu/{{ replace(program, "/", "-") }} \
      -DMOONBIT_PROGRAM={{ if program =~ "/" { program } else { "cmd/" + program } }} \
      "-DSDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfig.qemu" qemu

# Remove every build output (MoonBit, ESP-IDF, QEMU).
clean:
    rm -rf _build

# Flash PROGRAM (set ESPPORT or pass PORT; close any serial monitor first).
flash program="blink" port=default_port: (build program)
    #!/usr/bin/env bash
    set -euo pipefail
    program="$1"
    port="${2:-}"
    build="_build/esp/${program//\//-}"
    case "$port" in
      [Cc][Oo][Mm]*)
        base="${ESP32_FLASH_DIR:-}"
        if [ -z "$base" ]; then
          profile=$(powershell.exe -NoProfile -Command '$env:USERPROFILE' | tr -d '\r')
          base="$(wslpath -u "$profile")/esp32-flash"
        fi
        dest="$base/${program//\//-}"
        rm -rf "$dest"
        mkdir -p "$dest"
        # flash_args is ESP-IDF's list of "<offset> <file>" after one line of options.
        (cd "$build" && cp --parents flash_args flasher_args.json $(tail -n +2 flash_args | cut -d' ' -f2) "$dest/")
        read -r chip before after < <(python -c 'import json,sys; a=json.load(open(sys.argv[1]))["extra_esptool_args"]; print(a["chip"], a["before"], a["after"])' "$dest/flasher_args.json")
        powershell.exe -NoProfile -Command "Set-Location -LiteralPath '$(wslpath -w "$dest")'; python -m esptool --chip $chip -p $port -b 460800 --before $before --after $after write-flash '@flash_args'; exit \$LASTEXITCODE"
        ;;
      *)
        idf.py -C firmware -B "$build" ${port:+-p "$port"} flash
        ;;
    esac

# Serial monitor on PORT or ESPPORT (exit with Ctrl-]). DTR and RTS stay low:
# closing a port opened with them high resets the board.
monitor port=default_port:
    #!/usr/bin/env bash
    set -euo pipefail
    port="${1:-}"
    if [ -z "$port" ]; then
      echo "Set ESPPORT or pass a port: just monitor <COM5 or /dev/ttyACM0>" >&2
      exit 1
    fi
    case "$port" in
      [Cc][Oo][Mm]*)
        powershell.exe -NoProfile -Command "python -m serial.tools.miniterm $port 115200 --dtr 0 --rts 0"
        ;;
      *)
        python -m serial.tools.miniterm "$port" 115200 --dtr 0 --rts 0
        ;;
    esac
