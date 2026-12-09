// Latency histogram of a repeated stage over a report window, for real-time
// loops: log-linear bucketing, so recording and reading percentiles allocate
// and sort nothing.

///|
/// Sub-buckets per power of two.
const SUB_BUCKETS : Int32 = 16

///|
/// The longest duration (in microseconds) percentiles resolve; above it they
/// report `max_us`.
pub const MAX_TRACKED_US : Int64 = 1048575L

///|
const BUCKETS : Int32 = 273

///|
fn bucket_of(duration_us : Int64) -> Int32 {
  if duration_us <= 0L {
    return 0
  }
  if duration_us > MAX_TRACKED_US {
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
/// Tracks durations (in microseconds) of one stage over a window against a
/// time budget.
pub struct LatencyTracker {
  budget_us : Int64
  priv counts : FixedArray[Int32]
  priv mut count : Int32
  priv mut total_us : Int64
  priv mut max_us : Int64
  priv mut over_budget_count : Int32
}

///|
pub fn LatencyTracker::LatencyTracker(budget_us~ : Int64) -> LatencyTracker {
  {
    budget_us,
    counts: FixedArray::make(BUCKETS, 0),
    count: 0,
    total_us: 0L,
    max_us: 0L,
    over_budget_count: 0,
  }
}

///|
pub fn LatencyTracker::record_us(
  self : LatencyTracker,
  duration_us : Int64,
) -> Unit {
  let clamped = if duration_us < 0L { 0L } else { duration_us }
  self.counts[bucket_of(clamped)] += 1
  self.count += 1
  self.total_us += clamped
  if clamped > self.max_us {
    self.max_us = clamped
  }
  if clamped > self.budget_us {
    self.over_budget_count += 1
  }
}

///|
pub fn LatencyTracker::sample_count(self : LatencyTracker) -> Int32 {
  self.count
}

///|
pub fn LatencyTracker::mean_us(self : LatencyTracker) -> Double {
  if self.count == 0 {
    0.0
  } else {
    self.total_us.to_double() / self.count.to_double()
  }
}

///|
pub fn LatencyTracker::max_us(self : LatencyTracker) -> Int64 {
  self.max_us
}

///|
pub fn LatencyTracker::over_budget_count(self : LatencyTracker) -> Int32 {
  self.over_budget_count
}

///|
/// Nearest rank, rounded up to its bucket's upper bound.
pub fn LatencyTracker::percentile_us(
  self : LatencyTracker,
  percent : Int32,
) -> Int64 {
  guard self.count > 0 else { return 0L }
  let rank = ((percent * self.count + 99) / 100).clamp(min=1, max=self.count)
  let mut seen = 0
  // The last bucket also holds everything longer, so it has no upper bound.
  for index in 0..<(BUCKETS - 1) {
    seen += self.counts[index]
    if seen >= rank {
      return bucket_upper(index).min(self.max_us)
    }
  }
  self.max_us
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
    "mean=\{self.mean_us().round().to_int64()} p99=\{self.percentile_us(99)} max=\{self.max_us()} over_budget=\{self.over_budget_count()}",
  )
}
