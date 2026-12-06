// Bindings to the ESP-IDF services MoonBit firmware uses. `esp_idf.c` implements
// the `moonbit_esp32s3_*` functions on the chip; functions bound directly to
// ESP-IDF symbols use only fixed-width C types, so the prototypes moonc emits
// match the ESP-IDF declarations exactly.

///|
/// An ESP-IDF call failed with this `esp_err_t`.
pub(all) suberror EspError {
  EspError(Int32)
}

///|
pub impl Show for EspError with fn output(self, logger) {
  let EspError(code) = self
  logger.write_string("esp_err_t 0x\{code.to_string(radix=16)}")
}

///|
extern "c" fn ffi_gpio_output(pin : Int32, high : Bool) -> Int32 = "moonbit_esp32s3_gpio_output"

///|
extern "c" fn ffi_gpio_write(pin : Int32, high : Bool) -> Unit = "moonbit_esp32s3_gpio_write"

///|
extern "c" fn ffi_sleep_ms(ms : Int32) -> Unit = "moonbit_esp32s3_sleep_ms"

///|
/// A GPIO configured as a push-pull output.
pub struct OutputPin {
  priv pin : Int32
}

///|
/// Reset `pin`, drive it to `high`, then enable it as an output, so the pin
/// never glitches to the other level.
pub fn OutputPin::OutputPin(
  pin : Int32,
  high~ : Bool,
) -> OutputPin raise EspError {
  let code = ffi_gpio_output(pin, high)
  guard code == 0 else { raise EspError(code) }
  { pin, }
}

///|
pub fn OutputPin::write(self : OutputPin, high : Bool) -> Unit {
  ffi_gpio_write(self.pin, high)
}

///|
/// Block the calling task for `ms` milliseconds (FreeRTOS `vTaskDelay`), so
/// other tasks, including the idle task the watchdog checks, keep running.
pub fn sleep_ms(ms : Int32) -> Unit {
  guard ms >= 0 else { abort("sleep_ms: negative duration \{ms}") }
  ffi_sleep_ms(ms)
}

///|
/// Microseconds since boot (`esp_timer_get_time`).
pub extern "c" fn uptime_us() -> Int64 = "esp_timer_get_time"

///|
/// 32 random bits from the hardware RNG (`esp_random`).
pub extern "c" fn random() -> UInt32 = "esp_random"

///|
/// Free heap bytes in all regions (`esp_get_free_heap_size`).
pub extern "c" fn free_heap() -> UInt32 = "esp_get_free_heap_size"

///|
/// The lowest `free_heap` since boot (`esp_get_minimum_free_heap_size`).
pub extern "c" fn min_free_heap() -> UInt32 = "esp_get_minimum_free_heap_size"

///|
/// MoonBit allocations since boot. Only the MoonBit runtime's allocations are
/// counted (firmware/components/moonbit/moonbit_alloc.c), not ESP-IDF's.
pub extern "c" fn moonbit_allocations() -> Int64 = "moonbit_esp32s3_allocations"

///|
/// Bytes of MoonBit objects alive now, as allocated block sizes.
pub extern "c" fn moonbit_heap_live_bytes() -> Int32 = "moonbit_esp32s3_heap_live_bytes"

///|
/// The most `moonbit_heap_live_bytes` has been since boot.
pub extern "c" fn moonbit_heap_peak_bytes() -> Int32 = "moonbit_esp32s3_heap_peak_bytes"

///|
/// The least stack the calling task has had unused since it started.
pub extern "c" fn stack_unused_bytes() -> Int32 = "moonbit_esp32s3_stack_unused_bytes"
