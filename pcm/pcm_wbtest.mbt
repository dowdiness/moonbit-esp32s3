///|
test "prop: scaled samples round to nearest, exact halves to even" {
  @qc.quick_check_fn(
    (input : (Int32, UInt16)) => {
      // k in -32767..=32766 plus a fraction in [0, 1) in 1/256 steps: exact
      // in Float as well as Double.
      let k = (input.0 % 65534 + 65534) % 65534 - 32767
      // Every other case is an exact half.
      let fraction = if input.1 % 2 == 0 {
        128
      } else {
        input.1.to_int() / 2 % 256
      }
      let expected = if fraction * 2 < 256 {
        k
      } else if fraction * 2 > 256 {
        k + 1
      } else if k % 2 == 0 {
        k
      } else {
        k + 1
      }
      let scaled = k.to_double() + fraction.to_double() / 256.0
      round_scaled_double(scaled) == expected &&
      round_scaled_float(Float::from_double(scaled)) == expected
    },
    max_success=5000,
  )
}
