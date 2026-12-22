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
#include "freertos/FreeRTOS.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"

// Console output.
//
// Writing to the USB-Serial/JTAG console waits for its 64-byte FIFO whenever
// the host has not emptied it yet, and up to 50 ms for a host that stopped
// reading: printing a 400-byte audio report directly added 0.3 to 1.1 ms on
// the board; queued it takes 0.15 ms. So `println` only encodes
// its line into a stream buffer, and a task on the other core writes the
// buffer to stdout. A line that does not fit is dropped whole, and the console task
// reports the dropped bytes. `eprintln` and panics wait for the buffer to
// drain first, so nothing printed before an error is lost or reordered.

#define CONSOLE_BUFFER_BYTES 8192
#define CONSOLE_CHUNK_BYTES 256
// The longest wait for buffered output to reach stdout before an error
// message or exit; the console needs about 5 ms per kilobyte.
#define CONSOLE_DRAIN_TIMEOUT_MS 500

static StreamBufferHandle_t console_buffer;
// Bytes `println` queued, and bytes the console task wrote: each has one
// writer, so plain 32-bit loads and stores suffice.
static volatile uint32_t console_queued;
static volatile uint32_t console_written;
static uint32_t console_dropped;  // updated with __atomic builtins

static void console_task(void *arg) {
  (void)arg;
  uint8_t chunk[CONSOLE_CHUNK_BYTES];
  for (;;) {
    size_t n = xStreamBufferReceive(console_buffer, chunk, sizeof(chunk), portMAX_DELAY);
    fwrite(chunk, 1, n, stdout);
    uint32_t dropped = __atomic_exchange_n(&console_dropped, 0, __ATOMIC_RELAXED);
    if (dropped > 0) {
      fprintf(stdout, "[console: %u bytes dropped]\n", (unsigned)dropped);
    }
    if (xStreamBufferIsEmpty(console_buffer)) {
      fflush(stdout);
    }
    console_written += n;
  }
}

// Wait, up to CONSOLE_DRAIN_TIMEOUT_MS, until the console task has written
// everything `println` queued. Exported for app_main.
void moonbit_esp32s3_console_flush(void) {
  for (int waited = 0; console_written != console_queued && waited < CONSOLE_DRAIN_TIMEOUT_MS;
       waited++) {
    vTaskDelay(pdMS_TO_TICKS(1));
  }
  fflush(stdout);
}

MOONBIT_EXPORT void moonbit_runtime_init(int argc, char **argv) {
  (void)argc;
  (void)argv;
  console_buffer = xStreamBufferCreate(CONSOLE_BUFFER_BYTES, 1);
  if (console_buffer == NULL ||
      xTaskCreatePinnedToCore(console_task, "moonbit_console", 3072, NULL, tskIDLE_PRIORITY + 1,
                              NULL, portNUM_PROCESSORS - 1 - xPortGetCoreID()) != pdPASS) {
    esp_system_abort("MoonBit console: out of memory");
  }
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
  moonbit_esp32s3_console_flush();
  esp_system_abort("MoonBit panic");
}

// The code point at str[*i], advancing *i past it. MoonBit strings are UTF-16
// and may hold unpaired surrogates; those become U+FFFD, as in the host
// runtime's lossy conversion.
static uint32_t next_code_point(moonbit_string_t str, int32_t len, int32_t *i) {
  uint32_t c = str[(*i)++];
  if (c >= 0xD800 && c <= 0xDBFF && *i < len && str[*i] >= 0xDC00 && str[*i] <= 0xDFFF) {
    return 0x10000 + ((c - 0xD800) << 10) + (str[(*i)++] - 0xDC00);
  }
  return (c >= 0xD800 && c <= 0xDFFF) ? 0xFFFD : c;
}

static size_t utf8_length(uint32_t c) { return c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4; }

static size_t encode_utf8(uint32_t c, uint8_t *out) {
  if (c < 0x80) {
    out[0] = (uint8_t)c;
    return 1;
  }
  if (c < 0x800) {
    out[0] = 0xC0 | (c >> 6);
    out[1] = 0x80 | (c & 0x3F);
    return 2;
  }
  if (c < 0x10000) {
    out[0] = 0xE0 | (c >> 12);
    out[1] = 0x80 | ((c >> 6) & 0x3F);
    out[2] = 0x80 | (c & 0x3F);
    return 3;
  }
  out[0] = 0xF0 | (c >> 18);
  out[1] = 0x80 | ((c >> 12) & 0x3F);
  out[2] = 0x80 | ((c >> 6) & 0x3F);
  out[3] = 0x80 | (c & 0x3F);
  return 4;
}

// `println`: queue the line and a newline for the console task.
MOONBIT_EXPORT void moonbit_println(moonbit_string_t str) {
  int32_t len = Moonbit_array_length(str);
  size_t bytes = 1;
  for (int32_t i = 0; i < len;) {
    bytes += utf8_length(next_code_point(str, len, &i));
  }
  if (xStreamBufferSpacesAvailable(console_buffer) < bytes) {
    __atomic_fetch_add(&console_dropped, (uint32_t)bytes, __ATOMIC_RELAXED);
    return;
  }
  // Only this task writes to the buffer, so the space checked above stays
  // available while the chunks go in.
  uint8_t chunk[CONSOLE_CHUNK_BYTES];
  size_t used = 0;
  for (int32_t i = 0; i < len;) {
    // Room for the longest code point and the final newline.
    if (used + 4 + 1 > sizeof(chunk)) {
      xStreamBufferSend(console_buffer, chunk, used, 0);
      used = 0;
    }
    used += encode_utf8(next_code_point(str, len, &i), chunk + used);
  }
  chunk[used++] = '\n';
  xStreamBufferSend(console_buffer, chunk, used, 0);
  console_queued += bytes;
}

// `abort(msg)` prints its message through this before calling moonbit_panic.
// It writes directly, after the queued output, so the message is the last
// thing printed before the panic.
MOONBIT_EXPORT void moonbit_eprintln(moonbit_string_t str) {
  moonbit_esp32s3_console_flush();
  int32_t len = Moonbit_array_length(str);
  uint8_t code_point[4];
  flockfile(stderr);
  for (int32_t i = 0; i < len;) {
    size_t n = encode_utf8(next_code_point(str, len, &i), code_point);
    for (size_t k = 0; k < n; k++) {
      putc_unlocked(code_point[k], stderr);
    }
  }
  putc_unlocked('\n', stderr);
  funlockfile(stderr);
}
