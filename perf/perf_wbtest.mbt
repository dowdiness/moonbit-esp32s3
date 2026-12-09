///|
test "prop: a duration's bucket is the one whose bounds contain it" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let us = if bits % 2 == 0 {
        bits.abs().to_int64()
      } else {
        (bits.abs() % 70_000).to_int64()
      }
      guard us >= 0L else { true }
      let index = bucket_of(us)
      let lower = if index == 0 { 0L } else { bucket_upper(index - 1) + 1L }
      if index == BUCKETS - 1 {
        us >= lower
      } else {
        lower <= us && us <= bucket_upper(index)
      }
    },
    max_success=5000,
  )
}
