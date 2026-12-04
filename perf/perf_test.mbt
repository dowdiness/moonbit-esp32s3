///|
/// A duration: mostly a realistic few microseconds to milliseconds, sometimes
/// any Int.
fn duration(bits : Int32) -> Int32 {
  match (bits % 4 + 4) % 4 {
    0 => bits
    1 => (bits / 4 % 16 + 16) % 16
    _ => (bits / 4 % 20_000 + 20_000) % 20_000
  }
}

///|
test "prop: a window agrees with its sorted durations" {
  @qc.quick_check_fn(
    (input : (Int32, Array[Int32], Int32)) => {
      let budget_us = duration(input.0)
      let durations = input.1.map(duration).filter(us => us >= 0)
      let percent = (input.2 % 100 + 100) % 100 + 1
      let timing = @perf.Timing(budget_us~)
      for us in durations {
        timing.add(us)
      }
      let sorted = durations.copy()
      sorted.sort()
      let count = sorted.length()
      guard count > 0 else {
        timing.count() == 0 &&
        timing.mean() == 0.0 &&
        timing.max() == 0 &&
        timing.over_budget() == 0 &&
        timing.percentile(percent) == 0
      }
      let total = sorted.fold(init=0L, (sum, us) => sum + us.to_int64())
      // Nearest rank: the smallest duration with at least `percent`% of the
      // window at or below it.
      let exact = sorted[((percent * count + 99) / 100).clamp(min=1, max=count) -
        1]
      let reported = timing.percentile(percent)
      let bounded = if exact < 16 {
        reported == exact
      } else if exact > @perf.LONGEST_BUCKETED_US {
        reported == sorted[count - 1]
      } else {
        reported >= exact && reported.to_double() <= exact.to_double() * 1.0625
      }
      timing.count() == count &&
      timing.mean() == total.to_double() / count.to_double() &&
      timing.max() == sorted[count - 1] &&
      timing.over_budget() == durations.filter(us => us > budget_us).length() &&
      bounded &&
      reported <= timing.max()
    },
    max_success=500,
  )
}

///|
test "prop: reset gives a window that only sees later durations" {
  @qc.quick_check_fn((input : (Array[Int32], Array[Int32])) => {
    let before = input.0.map(duration).filter(us => us >= 0)
    let after = input.1.map(duration).filter(us => us >= 0)
    let reused = @perf.Timing(budget_us=1000)
    let fresh = @perf.Timing(budget_us=1000)
    for us in before {
      reused.add(us)
    }
    reused.reset()
    for us in after {
      reused.add(us)
      fresh.add(us)
    }
    reused.count() == fresh.count() &&
    reused.mean() == fresh.mean() &&
    reused.max() == fresh.max() &&
    reused.over_budget() == fresh.over_budget() &&
    [1, 50, 99, 100].all(p => reused.percentile(p) == fresh.percentile(p))
  })
}
