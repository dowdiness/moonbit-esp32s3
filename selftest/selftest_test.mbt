///|
test "the reference report is what the host computes" {
  assert_eq(
    @selftest.report(@selftest.REFERENCE_SEED),
    @selftest.REFERENCE_REPORT,
  )
}

///|
test "wrapping_mix wraps on overflow" {
  // 1103515245 * 7 + 12345 = 7724619060, which wraps to -865315532 in 32 bits.
  let x = -865315532
  assert_eq(@selftest.wrapping_mix(7, 1), x ^ (x >> 13))
}

///|
test "sorted_samples are ascending and in range" {
  let samples = @selftest.sorted_samples(-12345, 64)
  assert_eq(samples.length(), 64)
  for i in 1..<samples.length() {
    assert_true(samples[i - 1] <= samples[i])
  }
  assert_true(samples.iter().all(x => x >= 0 && x < 1000))
}

///|
test "word_counts counts repeated words" {
  let counts = @selftest.word_counts("to be or not to be")
  assert_eq(counts.get("to"), Some(2))
  assert_eq(counts.get("be"), Some(2))
  assert_eq(counts.get("or"), Some(1))
  assert_eq(counts.length(), 4)
}

///|
test "one_pole_step approaches the step from below" {
  let y = @selftest.one_pole_step(0.5, 3)
  assert_eq(y, 0.875)
}
