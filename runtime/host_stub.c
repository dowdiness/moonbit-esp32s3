// Host definitions of the symbols runtime.mbt binds, so packages importing
// `runtime` link under `moon build --target native`. The counters exist only
// in the firmware (components/moonbit/moonbit_alloc.c).
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF firmware only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT int64_t moonbit_esp32s3_allocations(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_heap_live_bytes(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_heap_peak_bytes(void) { host_unsupported(__func__); }
