// ESP-IDF port of the host-OS parts of the MoonBit native runtime.
//
// The toolchain's lib/runtime/runtime.c (object model, reference counting,
// allocation through newlib malloc/free) is portable and compiled as-is. The
// functions below normally come from env.c and backtrace.c, which need host OS
// APIs (argv, getentropy, libbacktrace). Add a function here only when a
// firmware link needs it.
//
// The runtime's reference counts are not atomic: MoonBit code runs in one
// FreeRTOS task (the main task) and never in an interrupt handler.
#include <moonbit.h>
#include <moonbit_runtime.h>
#include <stdint.h>
#include <stdio.h>

#include "esp_random.h"
#include "esp_system.h"

MOONBIT_EXPORT void moonbit_runtime_init(int argc, char **argv) {
  (void)argc;
  (void)argv;
  moonbit_allocator_init();
}

// Fills `buf` from the hardware RNG; core seeds its hash tables with this at
// startup. Without Wi-Fi/Bluetooth running (or bootloader_random_enable) ESP-IDF
// documents esp_random's output as pseudo-random, not true entropy.
MOONBIT_EXPORT int32_t moonbit_rt_get_random(moonbit_bytes_t buf) {
  esp_fill_random(buf, (size_t)Moonbit_array_length(buf));
  return 0;
}

// MoonBit `abort`/`panic`, failed bounds checks and similar runtime errors end
// here. esp_system_abort prints the reason and a backtrace, then the panic
// handler acts as configured (CONFIG_ESP_SYSTEM_PANIC, reboot by default).
MOONBIT_EXPORT _Noreturn void moonbit_panic(void) {
  fflush(stdout);
  esp_system_abort("MoonBit panic");
}

// Writes `str` and a newline as UTF-8. MoonBit strings are UTF-16 and may hold
// unpaired surrogates; those become U+FFFD, as in the host runtime's lossy
// conversion.
static void write_line(FILE *stream, moonbit_string_t str) {
  int32_t len = Moonbit_array_length(str);
  flockfile(stream);
  for (int32_t i = 0; i < len; i++) {
    uint32_t c = str[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < len && str[i + 1] >= 0xDC00 &&
        str[i + 1] <= 0xDFFF) {
      c = 0x10000 + ((c - 0xD800) << 10) + (str[++i] - 0xDC00);
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      c = 0xFFFD;
    }
    if (c < 0x80) {
      putc_unlocked(c, stream);
    } else if (c < 0x800) {
      putc_unlocked(0xC0 | (c >> 6), stream);
      putc_unlocked(0x80 | (c & 0x3F), stream);
    } else if (c < 0x10000) {
      putc_unlocked(0xE0 | (c >> 12), stream);
      putc_unlocked(0x80 | ((c >> 6) & 0x3F), stream);
      putc_unlocked(0x80 | (c & 0x3F), stream);
    } else {
      putc_unlocked(0xF0 | (c >> 18), stream);
      putc_unlocked(0x80 | ((c >> 12) & 0x3F), stream);
      putc_unlocked(0x80 | ((c >> 6) & 0x3F), stream);
      putc_unlocked(0x80 | (c & 0x3F), stream);
    }
  }
  putc_unlocked('\n', stream);
  funlockfile(stream);
}

// `println`.
MOONBIT_EXPORT void moonbit_println(moonbit_string_t str) { write_line(stdout, str); }

// `abort(msg)` prints its message through this before calling moonbit_panic.
// stderr and stdout share the ESP-IDF console.
MOONBIT_EXPORT void moonbit_eprintln(moonbit_string_t str) {
  fflush(stdout);
  write_line(stderr, str);
}
