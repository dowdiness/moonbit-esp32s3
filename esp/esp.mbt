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
  logger.write_string(self.name())
}

///|
/// The error's name in ESP-IDF's documentation; its number if it belongs to one
/// driver only (`esp_err.h` and that driver's header list them).
fn EspError::name(self : EspError) -> String {
  let EspError(code) = self
  match code {
    -1 => "ESP_FAIL"
    0x101 => "ESP_ERR_NO_MEM"
    0x102 => "ESP_ERR_INVALID_ARG"
    0x103 => "ESP_ERR_INVALID_STATE"
    0x104 => "ESP_ERR_INVALID_SIZE"
    0x105 => "ESP_ERR_NOT_FOUND"
    0x106 => "ESP_ERR_NOT_SUPPORTED"
    0x107 => "ESP_ERR_TIMEOUT"
    0x108 => "ESP_ERR_INVALID_RESPONSE"
    0x109 => "ESP_ERR_INVALID_CRC"
    0x10A => "ESP_ERR_INVALID_VERSION"
    0x10B => "ESP_ERR_INVALID_MAC"
    0x10C => "ESP_ERR_NOT_FINISHED"
    0x10D => "ESP_ERR_NOT_ALLOWED"
    _ => "esp_err_t 0x\{code.to_string(radix=16)}"
  }
}

///|
/// Raise the error an ESP-IDF call returned; 0 is success.
pub fn check(code : Int32) -> Unit raise EspError {
  guard code == 0 else { raise EspError(code) }
}

///|
/// The value of a call that returns one, or else its negated error.
pub fn check_value(result : Int32) -> Int32 raise EspError {
  guard result >= 0 else { raise EspError(-result) }
  result
}

///|
extern "c" fn ffi_gpio_output(pin : Int32, high : Bool) -> Int32 = "moonbit_esp32s3_gpio_output"

///|
extern "c" fn ffi_gpio_write(pin : Int32, high : Bool) -> Unit = "moonbit_esp32s3_gpio_write"

///|
extern "c" fn ffi_gpio_input(
  pin : Int32,
  pull_up : Bool,
  pull_down : Bool,
) -> Int32 = "moonbit_esp32s3_gpio_input"

///|
extern "c" fn ffi_gpio_read(pin : Int32) -> Bool = "moonbit_esp32s3_gpio_read"

///|
extern "c" fn ffi_sleep_ms(ms : Int32) -> Unit = "moonbit_esp32s3_sleep_ms"

///|
extern "c" fn ffi_free_heap_bytes() -> UInt32 = "esp_get_free_heap_size"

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
  check(ffi_gpio_output(pin, initial is High))
  { pin, }
}

///|
pub fn OutputPin::set_level(self : OutputPin, level : LogicLevel) -> Unit {
  ffi_gpio_write(self.pin, level is High)
}

///|
pub fn OutputPin::set_high(self : OutputPin) -> Unit {
  self.set_level(High)
}

///|
pub fn OutputPin::set_low(self : OutputPin) -> Unit {
  self.set_level(Low)
}

///|
/// What holds an input at a level while nothing drives it: one of the chip's
/// weak resistors, or nothing.
#derive(Debug, Eq)
pub(all) enum Pull {
  /// To 3.3 V: a switch to ground needs no other resistor.
  Up
  /// To ground.
  Down
  Floating
}

///|
/// A GPIO configured as an input.
pub struct InputPin {
  pin : Int32
}

///|
/// Reset `pin` and enable it as an input.
pub fn InputPin::InputPin(
  pin~ : Int32,
  pull~ : Pull = Floating,
) -> InputPin raise EspError {
  check(ffi_gpio_input(pin, pull is Up, pull is Down))
  { pin, }
}

///|
pub fn InputPin::level(self : InputPin) -> LogicLevel {
  if ffi_gpio_read(self.pin) {
    High
  } else {
    Low
  }
}

///|
/// Block the calling task (FreeRTOS `vTaskDelay`), so other tasks, including
/// the idle task the watchdog checks, keep running. Rounded up to whole
/// milliseconds.
pub fn sleep(duration : @time.Duration) -> Unit {
  ffi_sleep_ms(whole_ms(duration))
}

///|
/// How long to wait, as C functions take it: in milliseconds, rounded up. A
/// negative wait, or one of more than 24 days, is a mistake in the program and
/// stops it.
pub fn whole_ms(wait : @time.Duration) -> Int32 {
  guard wait >= @time.zero && wait <= @time.ms(@int.MAX_VALUE) else {
    abort("cannot wait for \{wait}")
  }
  (wait + @time.us(999L)).in_ms().to_int()
}

///|
extern "c" fn ffi_uptime_us() -> Int64 = "esp_timer_get_time"

///|
pub fn now() -> @time.Instant {
  @time.Instant::after_boot(@time.us(ffi_uptime_us()))
}

///|
/// 32 random bits from the hardware RNG (`esp_random`).
pub extern "c" fn random() -> UInt32 = "esp_random"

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
    free_bytes: ffi_free_heap_bytes(),
    min_free_bytes: ffi_min_free_heap_bytes(),
    min_free_stack_bytes: ffi_min_free_stack_bytes(),
  }
}
