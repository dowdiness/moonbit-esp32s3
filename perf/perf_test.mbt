///|
/// A duration: mostly a realistic few microseconds to milliseconds, sometimes
/// larger values.
fn duration(bits : Int32) -> Int64 {
  match (bits % 4 + 4) % 4 {
    0 => bits.to_int64()
    1 => ((bits / 4 % 16 + 16) % 16).to_int64()
    _ => ((bits / 4 % 20_000 + 20_000) % 20_000).to_int64()
  }
}

///|
test "prop: a window agrees with its sorted durations" {
  @qc.quick_check_fn(
    (input : (Int32, Array[Int32], Int32)) => {
      let budget_us = duration(input.0)
      let durations = input.1.map(duration).filter(us => us >= 0L)
      let percent = (input.2 % 100 + 100) % 100 + 1
      let tracker = @perf.LatencyTracker(budget_us~)
      for us in durations {
        tracker.record_us(us)
      }
      let sorted = durations.copy()
      sorted.sort()
      let count = sorted.length()
      guard count > 0 else {
        tracker.sample_count() == 0 &&
        tracker.mean_us() == 0.0 &&
        tracker.max_us() == 0L &&
        tracker.over_budget_count() == 0 &&
        tracker.percentile_us(percent) == 0L
      }
      let total = sorted.fold(init=0L, (sum, us) => sum + us)
      // Nearest rank: the smallest duration with at least `percent`% of the
      // window at or below it.
      let exact = sorted[((percent * count + 99) / 100).clamp(min=1, max=count) -
        1]
      let reported = tracker.percentile_us(percent)
      let bounded = if exact < 16L {
        reported == exact
      } else if exact > @perf.MAX_TRACKED_US {
        reported == sorted[count - 1]
      } else {
        reported >= exact && reported.to_double() <= exact.to_double() * 1.0625
      }
      tracker.sample_count() == count &&
      tracker.mean_us() == total.to_double() / count.to_double() &&
      tracker.max_us() == sorted[count - 1] &&
      tracker.over_budget_count() ==
      durations.filter(us => us > budget_us).length() &&
      bounded &&
      reported <= tracker.max_us()
    },
    max_success=500,
  )
}

///|
test "prop: reset gives a window that only sees later durations" {
  @qc.quick_check_fn((input : (Array[Int32], Array[Int32])) => {
    let before = input.0.map(duration).filter(us => us >= 0L)
    let after = input.1.map(duration).filter(us => us >= 0L)
    let reused = @perf.LatencyTracker(budget_us=1000L)
    let fresh = @perf.LatencyTracker(budget_us=1000L)
    for us in before {
      reused.record_us(us)
    }
    reused.reset()
    for us in after {
      reused.record_us(us)
      fresh.record_us(us)
    }
    reused.sample_count() == fresh.sample_count() &&
    reused.mean_us() == fresh.mean_us() &&
    reused.max_us() == fresh.max_us() &&
    reused.over_budget_count() == fresh.over_budget_count() &&
    [1, 50, 99, 100].all(p => reused.percentile_us(p) == fresh.percentile_us(p))
  })
}
