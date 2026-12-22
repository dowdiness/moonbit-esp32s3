// Latency histogram of a repeated stage over a report window, for real-time
// loops: log-linear bucketing, so recording and reading percentiles allocate
// and sort nothing.

///|
/// Sub-buckets per power of two.
const SUB_BUCKETS : Int32 = 16

///|
/// The longest duration percentiles resolve, about a second; above it they
/// report the maximum.
const LONGEST_RESOLVED_US : Int64 = 1048575L

///|
const BUCKETS : Int32 = 273

///|
fn bucket_of(duration_us : Int64) -> Int32 {
  if duration_us <= 0L {
    return 0
  }
  if duration_us > LONGEST_RESOLVED_US {
    return BUCKETS - 1
  }
  let us = duration_us.to_int()
  if us < SUB_BUCKETS {
    return us
  }
  let exponent = 31 - us.clz() // 4 or more: us >= 16
  let index = (exponent - 3) * SUB_BUCKETS + ((us >> (exponent - 4)) & 15)
  index.min(BUCKETS - 1)
}

///|
fn bucket_upper(index : Int32) -> Int64 {
  if index < SUB_BUCKETS {
    return index.to_int64()
  }
  let exponent = index / SUB_BUCKETS + 3
  let sub = index % SUB_BUCKETS
  (((SUB_BUCKETS + sub + 1) << (exponent - 4)) - 1).to_int64()
}

///|
/// Tracks how long one stage takes over a window, against a time budget.
pub struct LatencyTracker {
  budget : @time.Duration
  priv counts : FixedArray[Int32]
  priv mut count : Int32
  priv mut total_us : Int64
  priv mut max_us : Int64
  priv mut over_budget_count : Int32
}

///|
pub fn LatencyTracker::LatencyTracker(
  budget~ : @time.Duration,
) -> LatencyTracker {
  {
    budget,
    counts: FixedArray::make(BUCKETS, 0),
    count: 0,
    total_us: 0L,
    max_us: 0L,
    over_budget_count: 0,
  }
}

///|
pub fn LatencyTracker::record(
  self : LatencyTracker,
  duration : @time.Duration,
) -> Unit {
  let clamped = duration.in_us().max(0L)
  self.counts[bucket_of(clamped)] += 1
  self.count += 1
  self.total_us += clamped
  if clamped > self.max_us {
    self.max_us = clamped
  }
  if duration > self.budget {
    self.over_budget_count += 1
  }
}

///|
pub fn LatencyTracker::sample_count(self : LatencyTracker) -> Int32 {
  self.count
}

///|
/// Rounded down to the microsecond; zero without samples.
pub fn LatencyTracker::mean(self : LatencyTracker) -> @time.Duration {
  guard self.count > 0 else { return @time.zero }
  @time.us(self.total_us / self.count.to_int64())
}

///|
pub fn LatencyTracker::max(self : LatencyTracker) -> @time.Duration {
  @time.us(self.max_us)
}

///|
pub fn LatencyTracker::over_budget_count(self : LatencyTracker) -> Int32 {
  self.over_budget_count
}

///|
/// Nearest rank, rounded up to its bucket's upper bound.
pub fn LatencyTracker::percentile(
  self : LatencyTracker,
  percent : Int32,
) -> @time.Duration {
  guard self.count > 0 else { return @time.zero }
  let rank = ((percent * self.count + 99) / 100).clamp(min=1, max=self.count)
  let mut seen = 0
  // The last bucket also holds everything longer, so it has no upper bound.
  for index in 0..<(BUCKETS - 1) {
    seen += self.counts[index]
    if seen >= rank {
      return @time.us(bucket_upper(index).min(self.max_us))
    }
  }
  self.max()
}

///|
pub fn LatencyTracker::reset(self : LatencyTracker) -> Unit {
  self.counts.fill(0)
  self.count = 0
  self.total_us = 0L
  self.max_us = 0L
  self.over_budget_count = 0
}

///|
pub impl Show for LatencyTracker with fn output(self, logger) {
  logger.write_string(
    "mean=\{self.mean()} p99=\{self.percentile(99)} max=\{self.max()} over_budget=\{self.over_budget_count()}",
  )
}
