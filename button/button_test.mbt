///|
/// The changes in a series of `(ms, is_pressed)` readings, with their times.
fn changes(readings : Array[(Int32, Bool)]) -> Array[(Int32, @button.Change)] {
  let debouncer = @button.Debouncer(settling_time=@time.ms(20))
  let found = []
  for reading in readings {
    let (ms, is_pressed) = reading
    let now = @time.Instant::after_boot(@time.ms(ms))
    if debouncer.read(is_pressed, now~) is Some(change) {
      found.push((ms, change))
    }
  }
  found
}

///|
test "a press counts at once and its bounce does not" {
  @debug.assert_eq(
    changes([
      (100, false),
      (101, true),
      (102, false),
      (104, true),
      (150, true),
      (300, false),
      (301, true),
      (303, false),
      (400, false),
    ]),
    [(101, Pressed), (300, Released)],
  )
}

///|
test "a release during the settling time is seen after it" {
  @debug.assert_eq(
    changes([(0, true), (5, false), (19, false), (20, false), (60, false)]),
    [(0, Pressed), (20, Released)],
  )
}

///|
test "prop: presses and releases alternate, starting with a press" {
  @qc.quick_check_fn(
    (readings : Array[(UInt16, Bool)]) => {
      let mut ms = 0
      let readings = readings.map(reading => {
        ms += reading.0.to_int() % 40
        (ms, reading.1)
      })
      changes(readings)
      .mapi((i, change) => (change.1 is Pressed) == (i % 2 == 0))
      .all(ok => ok)
    },
    max_success=1000,
  )
}
