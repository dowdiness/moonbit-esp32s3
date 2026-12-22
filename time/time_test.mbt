///|
test "units agree" {
  assert_eq(@time.ms(3), @time.us(3_000L))
  assert_eq(@time.seconds(2), @time.ms(2_000))
  assert_eq(@time.us(2_999L).in_ms(), 2L)
  assert_eq(@time.ms(1_500).in_seconds(), 1.5)
  inspect(@time.ms(20), content="20000us")
}

///|
test "cycles round to the nearest" {
  // 128 frames at 48 kHz last 2666.67 us.
  assert_eq(@time.of_cycles(128, hz=48_000), @time.us(2_667L))
  assert_eq(@time.ms(20).cycles(hz=16_000), 320L)
  // Also backwards, and beyond 32 bits.
  assert_eq(@time.us(-1_000_000L).cycles(hz=1), -1L)
  assert_eq(@time.seconds(89_479).cycles(hz=48_000), 4_294_992_000L)
  // Beyond 64 bits in between.
  assert_eq(
    @time.us(768_614_337_000_000L).cycles(hz=24_000),
    18_446_744_088_000L,
  )
}

///|
test "prop: cycles survive the trip through a duration below 500 kHz" {
  @qc.quick_check_fn((input : (UInt16, UInt32)) => {
    let hz = (input.1 % 400_000U).reinterpret_as_int() + 1
    let count = input.0.to_int() - 32_768
    @time.of_cycles(count, hz~).cycles(hz~) == count.to_int64()
  })
}

///|
test "prop: later_by and since undo each other" {
  @qc.quick_check_fn((input : (Int32, Int32)) => {
    let start = @time.Instant::after_boot(@time.us(input.0.to_int64()))
    let delay = @time.us(input.1.to_int64())
    let end = start.later_by(delay)
    end.since(start) == delay && (end >= start) == (delay >= @time.zero)
  })
}
