// Rising edges on a GPIO, counted by the pulse counter (PCNT). The pin keeps
// whatever drives it, so a program can count edges of its own output.

///|
/// The C counter object (esp_idf.c); freeing it releases the PCNT unit.
priv type Counter

///|
extern "c" fn counter_new() -> Counter = "moonbit_esp32s3_edges_new"

///|
#borrow(counter)
extern "c" fn counter_open(counter : Counter, pin : Int32) -> Int32 = "moonbit_esp32s3_edges_open"

///|
#borrow(counter)
extern "c" fn counter_clear(counter : Counter) -> Int32 = "moonbit_esp32s3_edges_clear"

///|
#borrow(counter)
extern "c" fn counter_count(counter : Counter) -> Int64 = "moonbit_esp32s3_edges_count"

///|
#borrow(counter)
extern "c" fn counter_close(counter : Counter) -> Int32 = "moonbit_esp32s3_edges_close"

///|
/// Counts rising edges on a GPIO pin using the hardware PCNT peripheral.
pub struct RisingEdgeCounter {
  pin : Int32
  priv counter : Counter
}

///|
fn check(code : Int32) -> Unit raise @esp.EspError {
  guard code == 0 else { raise @esp.EspError(code) }
}

///|
/// Start counting rising edges on `pin` from 0.
pub fn RisingEdgeCounter::RisingEdgeCounter(
  pin~ : Int32,
) -> RisingEdgeCounter raise @esp.EspError {
  let counter = counter_new()
  check(counter_open(counter, pin))
  { pin, counter, }
}

///|
/// Open a rising-edge counter on `pin`, run `body`, and always release the
/// counter on return or error.
pub fn[T] RisingEdgeCounter::with_pin(
  pin~ : Int32,
  body : (RisingEdgeCounter) -> T raise,
) -> T raise {
  let counter = RisingEdgeCounter(pin~)
  let result = {
    errdefer (counter.close() catch { _ => () })
    body(counter)
  }
  counter.close()
  result
}

///|
/// Reset the edge count back to 0.
pub fn RisingEdgeCounter::reset(
  self : RisingEdgeCounter,
) -> Unit raise @esp.EspError {
  check(counter_clear(self.counter))
}

///|
pub fn RisingEdgeCounter::count(
  self : RisingEdgeCounter,
) -> Int64 raise @esp.EspError {
  let count = counter_count(self.counter)
  guard count >= 0L else { raise @esp.EspError((-count).to_int()) }
  count
}

///|
/// Release the counter; the value cannot be used afterwards.
pub fn RisingEdgeCounter::close(
  self : RisingEdgeCounter,
) -> Unit raise @esp.EspError {
  check(counter_close(self.counter))
}
