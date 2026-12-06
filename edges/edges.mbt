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
pub struct EdgeCounter {
  priv counter : Counter
}

///|
fn check(code : Int32) -> Unit raise @esp.EspError {
  guard code == 0 else { raise @esp.EspError(code) }
}

///|
/// Start counting rising edges on `pin` from 0.
pub fn EdgeCounter::EdgeCounter(pin : Int32) -> EdgeCounter raise @esp.EspError {
  let counter = counter_new()
  check(counter_open(counter, pin))
  { counter, }
}

///|
/// Count from 0 again.
pub fn EdgeCounter::clear(self : EdgeCounter) -> Unit raise @esp.EspError {
  check(counter_clear(self.counter))
}

///|
pub fn EdgeCounter::count(self : EdgeCounter) -> Int64 raise @esp.EspError {
  let count = counter_count(self.counter)
  guard count >= 0L else { raise @esp.EspError((-count).to_int()) }
  count
}

///|
/// Release the counter; the value cannot be used afterwards.
pub fn EdgeCounter::close(self : EdgeCounter) -> Unit raise @esp.EspError {
  check(counter_close(self.counter))
}
