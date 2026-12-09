// Bindings to the ESP-IDF services MoonBit firmware uses. `esp_idf.c` implements
// the `moonbit_esp32s3_*` functions on the chip; functions bound directly to
// ESP-IDF symbols use only fixed-width C types, so the prototypes moonc emits
// match the ESP-IDF declarations exactly.

///|
/// An ESP-IDF call failed with this `esp_err_t`.
#derive(Debug, Eq)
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
extern "c" fn ffi_min_free_heap_bytes() -> UInt32 = "esp_get_minimum_free_heap_size"

///|
extern "c" fn ffi_min_free_stack_bytes() -> Int32 = "moonbit_esp32s3_min_free_stack_bytes"

///|
/// Electrical logic level on a GPIO pin.
#derive(Debug, Eq)
pub(all) enum LogicLevel {
  Low
  High
}

///|
pub fn LogicLevel::inverted(self : LogicLevel) -> LogicLevel {
  match self {
    Low => High
    High => Low
  }
}

///|
/// A GPIO configured as a push-pull output.
pub struct OutputPin {
  pin : Int32
}

///|
/// Reset `pin`, drive it to `initial`, then enable it as an output, so the pin
/// never glitches to the other level.
pub fn OutputPin::OutputPin(
  pin~ : Int32,
  initial~ : LogicLevel,
) -> OutputPin raise EspError {
  let code = ffi_gpio_output(pin, initial is High)
  guard code == 0 else { raise EspError(code) }
  { pin, }
}

///|
pub fn OutputPin::set_high(self : OutputPin) -> Unit {
  ffi_gpio_write(self.pin, true)
}

///|
pub fn OutputPin::set_low(self : OutputPin) -> Unit {
  ffi_gpio_write(self.pin, false)
}

///|
pub fn OutputPin::set_level(self : OutputPin, level : LogicLevel) -> Unit {
  ffi_gpio_write(self.pin, level is High)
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
pub extern "c" fn free_heap_bytes() -> UInt32 = "esp_get_free_heap_size"

///|
/// ESP-IDF heap and FreeRTOS task stack headroom.
#derive(Debug, Eq)
pub(all) struct HeapInfo {
  free_bytes : UInt32
  min_free_bytes : UInt32
  min_free_stack_bytes : Int32
}

///|
pub impl Show for HeapInfo with fn output(self, logger) {
  logger.write_string(
    "free=\{self.free_bytes} min_free=\{self.min_free_bytes} stack_min_free=\{self.min_free_stack_bytes}",
  )
}

///|
/// Read the current ESP-IDF heap and main-task stack headroom.
pub fn heap_info() -> HeapInfo {
  {
    free_bytes: free_heap_bytes(),
    min_free_bytes: ffi_min_free_heap_bytes(),
    min_free_stack_bytes: ffi_min_free_stack_bytes(),
  }
}
