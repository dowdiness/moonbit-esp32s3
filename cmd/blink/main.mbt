///|
priv struct BlinkStep {
  lit : Bool
  duration : @time.Duration
}

///|
/// One cycle: three short flashes, then a long dark pause, so the pattern
/// cannot be mistaken for the factory firmware's steady blink.
let blink_pattern : Array[BlinkStep] = [
  { lit: true, duration: @time.ms(80), },
  { lit: false, duration: @time.ms(120), },
  { lit: true, duration: @time.ms(80), },
  { lit: false, duration: @time.ms(120), },
  { lit: true, duration: @time.ms(80), },
  { lit: false, duration: @time.ms(1520), },
]

///|
fn main {
  let led = @board.UserLed() catch { error => abort("user LED: \{error}") }
  let flashes = blink_pattern.filter(step => step.lit).length()
  let period = blink_pattern.fold(init=@time.zero, (total, step) => {
    total + step.duration
  })
  println("blink: user LED, \{flashes} flashes per \{period.in_ms()} ms")
  for cycle = 0; ; cycle = cycle + 1 {
    for step in blink_pattern {
      led.set_lit(step.lit)
      @esp.sleep(step.duration)
    }
    let uptime = @esp.now().since_boot()
    println("cycle \{cycle} uptime=\{uptime.in_ms()}ms \{@esp.heap_info()}")
  }
}
