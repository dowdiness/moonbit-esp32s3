// Timing of a repeated stage over a report window, for real-time loops: a
// log-linear histogram, so adding and reading percentiles allocate and sort
// nothing.

///|
/// Sub-buckets per power of two.
const SUB_BUCKETS : Int32 = 16

///|
/// The longest duration percentiles resolve; above it they report the max.
pub const LONGEST_BUCKETED_US : Int32 = 1048575

///|
const BUCKETS : Int32 = 273

///|
fn bucket_of(us : Int32) -> Int32 {
  if us < SUB_BUCKETS {
    return us.max(0)
  }
  let exponent = 31 - us.clz() // 4 or more: us >= 16
  let index = (exponent - 3) * SUB_BUCKETS + ((us >> (exponent - 4)) & 15)
  index.min(BUCKETS - 1)
}

///|
fn bucket_upper(index : Int32) -> Int32 {
  if index < SUB_BUCKETS {
    return index
  }
  let exponent = index / SUB_BUCKETS + 3
  let sub = index % SUB_BUCKETS
  ((SUB_BUCKETS + sub + 1) << (exponent - 4)) - 1
}

///|
/// Durations of one stage over a window, in microseconds, against a budget.
pub struct Timing {
  priv budget_us : Int32
  priv counts : FixedArray[Int32]
  priv mut count : Int32
  priv mut total : Int64
  priv mut max : Int32
  priv mut over_budget : Int32
}

///|
pub fn Timing::Timing(budget_us~ : Int32) -> Timing {
  {
    budget_us,
    counts: FixedArray::make(BUCKETS, 0),
    count: 0,
    total: 0,
    max: 0,
    over_budget: 0,
  }
}

///|
pub fn Timing::add(self : Timing, us : Int32) -> Unit {
  self.counts[bucket_of(us)] += 1
  self.count += 1
  self.total += us.to_int64()
  if us > self.max {
    self.max = us
  }
  if us > self.budget_us {
    self.over_budget += 1
  }
}

///|
pub fn Timing::count(self : Timing) -> Int32 {
  self.count
}

///|
pub fn Timing::mean(self : Timing) -> Double {
  if self.count == 0 {
    0.0
  } else {
    self.total.to_double() / self.count.to_double()
  }
}

///|
pub fn Timing::max(self : Timing) -> Int32 {
  self.max
}

///|
pub fn Timing::over_budget(self : Timing) -> Int32 {
  self.over_budget
}

///|
/// Nearest rank, rounded up to its bucket's bound.
pub fn Timing::percentile(self : Timing, percent : Int32) -> Int32 {
  guard self.count > 0 else { return 0 }
  let rank = ((percent * self.count + 99) / 100).clamp(min=1, max=self.count)
  let mut seen = 0
  // The last bucket also holds everything longer, so it has no upper bound.
  for index in 0..<(BUCKETS - 1) {
    seen += self.counts[index]
    if seen >= rank {
      return bucket_upper(index).min(self.max)
    }
  }
  self.max
}

///|
pub fn Timing::reset(self : Timing) -> Unit {
  self.counts.fill(0)
  self.count = 0
  self.total = 0
  self.max = 0
  self.over_budget = 0
}
