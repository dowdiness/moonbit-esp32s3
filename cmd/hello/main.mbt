///|
/// Allocating `report` calls between the two heap readings.
const HEAP_ROUNDS : Int32 = 200

///|
fn main {
  println("Hello from MoonBit on ESP32-S3!")
  let a = 123
  let b = 456
  println(a + b)

  // The same computations as on the host, so the output must match exactly.
  let reference = @selftest.report(@selftest.REFERENCE_SEED)
  println("reference: \{reference}")
  println(
    "reference check: \{if reference == @selftest.REFERENCE_REPORT { "OK" } else { "MISMATCH, expected \{@selftest.REFERENCE_REPORT}" }}",
  )

  // Values known only at run time.
  let seed = @esp.random().reinterpret_as_int()
  let start = @esp.uptime_us()
  let live = @selftest.report(seed)
  let elapsed = @esp.uptime_us() - start
  println("seed \{seed}: \{live}")
  println("report took \{elapsed} us")

  // Every MoonBit allocation is freed by reference counting, so the free heap
  // after the rounds equals the free heap before them.
  let before = @esp.heap_info().free_bytes
  for i in 0..<HEAP_ROUNDS {
    ignore(@selftest.report(seed + i))
  }
  let after = @esp.heap_info().free_bytes
  println(
    "heap check: \{if before == after { "OK" } else { "LEAK" }} (free before=\{before} after=\{after})",
  )
}
