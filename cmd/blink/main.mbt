///|
priv struct BlinkStep {
  lit : Bool
  duration_ms : Int32
}

///|
/// One cycle: three short flashes, then a long dark pause, so the pattern
/// cannot be mistaken for the factory firmware's steady blink.
let blink_pattern : Array[BlinkStep] = [
  { lit: true, duration_ms: 80, },
  { lit: false, duration_ms: 120, },
  { lit: true, duration_ms: 80, },
  { lit: false, duration_ms: 120, },
  { lit: true, duration_ms: 80, },
  { lit: false, duration_ms: 1520, },
]

///|
/// The XIAO ESP32-S3 user LED is wired active-low: driving the pin low lights it.
fn set_led(led : @esp.OutputPin, lit : Bool) -> Unit {
  if lit {
    led.set_low()
  } else {
    led.set_high()
  }
}

///|
fn main {
  let led = @esp.OutputPin(pin=@board.USER_LED_PIN, initial=High) catch {
    error => abort("GPIO\{@board.USER_LED_PIN} as output: \{error}")
  }
  let flashes = blink_pattern.filter(step => step.lit).length()
  let period_ms = blink_pattern.fold(init=0, (total, step) => {
    total + step.duration_ms
  })
  println("blink: GPIO\{led.pin}, \{flashes} flashes per \{period_ms} ms")
  for cycle = 0; ; cycle = cycle + 1 {
    for step in blink_pattern {
      set_led(led, step.lit)
      @esp.sleep_ms(step.duration_ms)
    }
    let heap = @esp.heap_info()
    println("cycle \{cycle} uptime_ms=\{@esp.uptime_us() / 1000} \{heap}")
  }
}
