// Host definitions of the symbols edges.mbt binds; PCNT exists only on the
// chip. Firmware links esp_idf.c instead.
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_edges_new(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_open(void *counter, int32_t pin) {
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_clear(void *counter) {
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int64_t moonbit_esp32s3_edges_count(void *counter) {
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_close(void *counter) {
  host_unsupported(__func__);
}
