// Counts the MoonBit runtime's heap use.
//
// project_include.cmake and this component's CMakeLists.txt compile the
// generated C and runtime.c with `malloc` and `free` renamed to the functions
// below, so every MoonBit allocation passes through here and nothing else does
// (ESP-IDF drivers and stdio still call malloc directly). The counters are not
// atomic: MoonBit code runs in one task.
#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>

#include "esp_heap_caps.h"

static int64_t allocations;
static int32_t live_bytes;
static int32_t peak_bytes;

void *moonbit_esp32s3_malloc(size_t size) {
  void *ptr = malloc(size);
  if (ptr) {
    allocations++;
    live_bytes += (int32_t)heap_caps_get_allocated_size(ptr);
    if (live_bytes > peak_bytes) {
      peak_bytes = live_bytes;
    }
  }
  return ptr;
}

void moonbit_esp32s3_free(void *ptr) {
  if (ptr) {
    live_bytes -= (int32_t)heap_caps_get_allocated_size(ptr);
  }
  free(ptr);
}

// MoonBit allocations since boot.
MOONBIT_FFI_EXPORT int64_t moonbit_esp32s3_allocations(void) { return allocations; }

// Bytes of MoonBit objects alive now, as allocated block sizes.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_heap_live_bytes(void) { return live_bytes; }

// The most `moonbit_esp32s3_heap_live_bytes` has been since boot.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_heap_peak_bytes(void) { return peak_bytes; }
