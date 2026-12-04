// Computations whose results depend on MoonBit semantics that the C toolchain
// must preserve: wrapping `Int` arithmetic, IEEE `Float`/`Double` rounding
// without fused multiply-add, strings, arrays and maps. Each result is the
// same on every native target, so the firmware compares `report` against
// `reference_report`, which the host tests check too.

///|
/// `rounds` steps of a 32-bit linear congruential generator mixed with an
/// arithmetic shift. The multiplications overflow, so the result relies on
/// two's-complement wrapping (C `-fwrapv`).
pub fn wrapping_mix(seed : Int32, rounds : Int32) -> Int32 {
  let mut x = seed
  for i in 0..<rounds {
    x = x * 1103515245 + 12345 + i
    x = x ^ (x >> 13)
  }
  x
}

///|
/// `count` pseudo-random values in `0..<1000` derived from `seed`, ascending.
pub fn sorted_samples(seed : Int32, count : Int32) -> Array[Int32] {
  let samples = []
  let mut x = seed
  for _ in 0..<count {
    x = wrapping_mix(x, 1)
    samples.push((x % 1000 + 1000) % 1000)
  }
  samples.sort()
  samples
}

///|
/// How often each space-separated word occurs in `text`.
pub fn word_counts(text : String) -> Map[String, Int32] {
  let counts = Map([])
  for word in text.split(" ") {
    let word = word.to_owned()
    counts[word] = counts.get(word).unwrap_or(0) + 1
  }
  counts
}

///|
/// Output of the one-pole low-pass filter `y += coeff * (x - y)` after a
/// unit step of `steps` samples, in single precision. Fusing the multiply and
/// add (C `-ffp-contract` other than `off`) changes the result.
pub fn one_pole_step(coeff : Float, steps : Int32) -> Float {
  let mut y : Float = 0
  for _ in 0..<steps {
    y = y + coeff * (1 - y)
  }
  y
}

///|
/// Root mean square of the reciprocals 1/1 .. 1/`count`, in double precision.
pub fn rms_reciprocals(count : Int32) -> Double {
  let mut sum = 0.0
  for i in 1..<=count {
    let x = 1.0 / i.to_double()
    sum = sum + x * x
  }
  (sum / count.to_double()).sqrt()
}

///|
/// One line with the result of every computation above for `seed`.
pub fn report(seed : Int32) -> String {
  let samples = sorted_samples(seed, 6).map(x => x.to_string())
  let counts = word_counts("to be or not to be")
  let words = counts.to_array().map(entry => "\{entry.0}:\{entry.1}").join(",")
  let pole = one_pole_step(0.01, 100 + (seed & 0xff))
  let rms = rms_reciprocals(1000 + (seed & 0xff))
  "mix=\{wrapping_mix(seed, 1000)} samples=\{samples.join(",")} words=\{words} pole=\{pole} rms=\{rms}"
}

///|
/// The seed of `reference_report`.
pub const REFERENCE_SEED : Int32 = 20261204

///|
/// `report(REFERENCE_SEED)` as computed on the host; any target where
/// `report(REFERENCE_SEED)` differs compiles MoonBit incorrectly.
pub const REFERENCE_REPORT : String = "mix=1331467569 samples=6,41,46,164,403,650 words=to:2,be:2,or:1,not:1 pole=0.8426467 rms=0.03894375714390337"
