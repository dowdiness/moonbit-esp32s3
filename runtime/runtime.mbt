// MoonBit native runtime allocation diagnostics.
//
// On ESP32-S3 these symbols are implemented by components/moonbit/moonbit_alloc.c
// (counting only MoonBit runtime allocations, not ESP-IDF's). On the host,
// host_stub.c satisfies linking and aborts if called.

///|
/// MoonBit allocations since boot. Only the MoonBit runtime's allocations are
/// counted, not ESP-IDF's.
pub extern "c" fn allocation_count() -> Int64 = "moonbit_esp32s3_allocations"

///|
extern "c" fn ffi_heap_live_bytes() -> Int32 = "moonbit_esp32s3_heap_live_bytes"

///|
extern "c" fn ffi_heap_peak_bytes() -> Int32 = "moonbit_esp32s3_heap_peak_bytes"

///|
/// Snapshot of the MoonBit runtime's allocator counters.
#derive(Debug, Eq)
pub(all) struct AllocationStats {
  allocations : Int64
  live_bytes : Int32
  peak_bytes : Int32
}

///|
pub impl Show for AllocationStats with fn output(self, logger) {
  logger.write_string(
    "moonbit_live=\{self.live_bytes} moonbit_peak=\{self.peak_bytes} allocations=\{self.allocations}",
  )
}

///|
/// Read the current MoonBit runtime allocator counters.
pub fn allocation_stats() -> AllocationStats {
  {
    allocations: allocation_count(),
    live_bytes: ffi_heap_live_bytes(),
    peak_bytes: ffi_heap_peak_bytes(),
  }
}
