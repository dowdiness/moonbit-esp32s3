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
extern "c" fn counter_close(counter : Counter) -> Unit = "moonbit_esp32s3_edges_close"

///|
/// Counts rising edges on a GPIO pin using the hardware PCNT peripheral.
pub struct RisingEdgeCounter {
  pin : Int32
  priv counter : Counter
  priv mut is_closed : Bool
}

///|
/// Start counting rising edges on `pin` from 0.
pub fn RisingEdgeCounter::RisingEdgeCounter(
  pin~ : Int32,
) -> RisingEdgeCounter raise @esp.EspError {
  let counter = counter_new()
  @esp.check(counter_open(counter, pin))
  { pin, counter, is_closed: false, }
}

///|
fn RisingEdgeCounter::check_open(self : RisingEdgeCounter) -> Unit {
  guard !self.is_closed else { abort("the edge counter is closed") }
}

///|
/// Reset the edge count back to 0.
pub fn RisingEdgeCounter::reset(
  self : RisingEdgeCounter,
) -> Unit raise @esp.EspError {
  self.check_open()
  @esp.check(counter_clear(self.counter))
}

///|
pub fn RisingEdgeCounter::count(
  self : RisingEdgeCounter,
) -> Int64 raise @esp.EspError {
  self.check_open()
  let count = counter_count(self.counter)
  guard count >= 0L else { raise @esp.EspError((-count).to_int()) }
  count
}

///|
/// Release the counter. It cannot be used afterwards, except to close it again,
/// which does nothing.
pub fn RisingEdgeCounter::close(self : RisingEdgeCounter) -> Unit {
  if !self.is_closed {
    self.is_closed = true
    counter_close(self.counter)
  }
}
