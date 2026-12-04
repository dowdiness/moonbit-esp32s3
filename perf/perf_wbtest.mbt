///|
test "prop: a duration's bucket is the one whose bounds contain it" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let us = if bits % 2 == 0 { bits.abs() } else { bits.abs() % 70_000 }
      guard us >= 0 else { true }
      let index = bucket_of(us)
      let lower = if index == 0 { 0 } else { bucket_upper(index - 1) + 1 }
      if index == BUCKETS - 1 {
        us >= lower
      } else {
        lower <= us && us <= bucket_upper(index)
      }
    },
    max_success=5000,
  )
}
