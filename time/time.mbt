// Lengths of time and points in time, so that no program has to remember which
// number is in milliseconds and which in microseconds. Both are a plain 64-bit
// integer at run time: using them allocates nothing.

///|
/// A length of time, to the microsecond.
#derive(Debug, Eq, Compare)
struct Duration(Int64)

///|
pub let zero : Duration = Duration(0L)

///|
pub fn us(microseconds : Int64) -> Duration {
  Duration(microseconds)
}

///|
pub fn ms(milliseconds : Int32) -> Duration {
  Duration(milliseconds.to_int64() * 1_000L)
}

///|
pub fn seconds(seconds : Int32) -> Duration {
  Duration(seconds.to_int64() * 1_000_000L)
}

///|
/// How long `count` cycles at `hz`, a positive frequency, last: frames at a
/// sample rate, for example.
pub fn of_cycles(count : Int32, hz~ : Int32) -> Duration {
  guard hz > 0 else { abort("not a frequency: \{hz} Hz") }
  Duration(divide_to_nearest(count.to_int64() * 1_000_000L, hz.to_int64()))
}

///|
/// The whole number of cycles at `hz` nearest to this duration.
pub fn Duration::cycles(self : Duration, hz~ : Int32) -> Int64 {
  guard hz > 0 else { abort("not a frequency: \{hz} Hz") }
  let hz = hz.to_int64()
  // Whole seconds apart from the rest: no product here overflows below 1 MHz.
  let whole_seconds = self.0 / 1_000_000L
  guard whole_seconds.abs() < @int64.MAX_VALUE / hz else {
    abort("too long to count cycles at \{hz} Hz: \{self}")
  }
  let rest = self.0 % 1_000_000L
  whole_seconds * hz + divide_to_nearest(rest * hz, 1_000_000L)
}

///|
/// Halves round away from zero.
fn divide_to_nearest(dividend : Int64, divisor : Int64) -> Int64 {
  let half = divisor / 2L
  (if dividend >= 0L { dividend + half } else { dividend - half }) / divisor
}

///|
pub fn Duration::in_us(self : Duration) -> Int64 {
  self.0
}

///|
/// Whole milliseconds, rounded down.
pub fn Duration::in_ms(self : Duration) -> Int64 {
  self.0 / 1_000L
}

///|
pub fn Duration::in_seconds(self : Duration) -> Double {
  self.0.to_double() / 1_000_000.0
}

///|
pub impl Add for Duration with fn add(self, other) {
  Duration(self.0 + other.0)
}

///|
pub impl Sub for Duration with fn sub(self, other) {
  Duration(self.0 - other.0)
}

///|
/// Always in microseconds, so that logged durations compare at a glance.
pub impl Show for Duration with fn output(self, logger) {
  logger.write_string("\{self.0}us")
}

///|
/// A point in time since the chip started.
#derive(Debug, Eq, Compare)
struct Instant(Duration)

///|
pub fn Instant::after_boot(elapsed : Duration) -> Instant {
  Instant(elapsed)
}

///|
pub fn Instant::since(self : Instant, earlier : Instant) -> Duration {
  self.0 - earlier.0
}

///|
pub fn Instant::since_boot(self : Instant) -> Duration {
  self.0
}

///|
pub fn Instant::later_by(self : Instant, delay : Duration) -> Instant {
  Instant(self.0 + delay)
}
