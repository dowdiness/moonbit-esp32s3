// Host definitions of the symbols esp.mbt binds, so packages importing `esp`
// link under `moon build --target native`. The services exist only on the
// chip: calling one on the host stops the program with the function's name.
// Firmware links esp_idf.c and ESP-IDF instead of this file.
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_gpio_output(int32_t pin, int32_t high) {
  (void)pin;
  (void)high;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_gpio_write(int32_t pin, int32_t high) {
  (void)pin;
  (void)high;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_gpio_input(int32_t pin, int32_t pull_up,
                                                      int32_t pull_down) {
  (void)pin;
  (void)pull_up;
  (void)pull_down;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_gpio_read(int32_t pin) {
  (void)pin;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_sleep_ms(int32_t ms) {
  (void)ms;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int64_t esp_timer_get_time(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT uint32_t esp_random(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT uint32_t esp_get_free_heap_size(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT uint32_t esp_get_minimum_free_heap_size(void) {
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_min_free_stack_bytes(void) {
  host_unsupported(__func__);
}
