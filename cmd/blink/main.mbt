///|
/// The XIAO ESP32-S3 user LED (USER_LED in Seeed's pin map). It is wired
/// active low: driving the pin low lights it.
const LED_PIN : Int32 = 21

///|
/// One cycle: three short flashes, then a long dark pause, so the pattern
/// cannot be mistaken for the factory firmware's steady blink.
let pattern : Array[(Bool, Int32)] = [
  (true, 80),
  (false, 120),
  (true, 80),
  (false, 120),
  (true, 80),
  (false, 1520),
]

///|
fn set_led(led : @esp.OutputPin, lit : Bool) -> Unit {
  led.write(!lit)
}

///|
fn main {
  let led = @esp.OutputPin(LED_PIN, high=true) catch {
    error => abort("GPIO\{LED_PIN} as output: \{error}")
  }
  let flashes = pattern.filter(step => step.0).length()
  let period_ms = pattern.fold(init=0, (total, step) => total + step.1)
  println("blink: GPIO\{LED_PIN}, \{flashes} flashes per \{period_ms} ms")
  for cycle = 0; ; cycle = cycle + 1 {
    for step in pattern {
      set_led(led, step.0)
      @esp.sleep_ms(step.1)
    }
    println(
      "cycle \{cycle} uptime_ms=\{@esp.uptime_us() / 1000} free_heap=\{@esp.free_heap()} min_free_heap=\{@esp.min_free_heap()}",
    )
  }
}
