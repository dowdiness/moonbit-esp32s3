// A test signal for I2S loopback and a checker for what comes back.

///|
fn pattern_value(frame : Int64) -> Int32 {
  ((frame * 40503L + 12345L) & 0xFFFFL).to_int()
}

///|
/// Frame `frame`'s left sample of the test signal.
pub fn pattern_left(frame : Int64) -> Int16 {
  Int16::from_int(pattern_value(frame) - 32768)
}

///|
/// Frame `frame`'s right sample of the test signal.
pub fn pattern_right(frame : Int64) -> Int16 {
  Int16::from_int((pattern_value(frame) ^ 0x5A5A) - 32768)
}

///|
/// Fill `block` with the test signal from frame `first_frame` on.
pub fn fill(block : @pcm.StereoBlock, first_frame : Int64) -> Unit {
  for frame in 0..<block.frames() {
    let n = first_frame + frame.to_int64()
    block.set(frame, left=pattern_left(n), right=pattern_right(n))
  }
}

///|
/// Compares received frames with the test signal: silence until the signal's
/// first frame, then every frame of the signal in order.
pub struct Checker {
  priv mut silent_frames : Int64
  priv mut locked : Bool
  priv mut next : Int64
  priv mut received : Int64
  priv mut matched : Int64
  priv mut mismatched : Int64
  priv mut first_mismatch : Int64
}

///|
pub fn Checker::Checker() -> Checker {
  {
    silent_frames: 0,
    locked: false,
    next: 0,
    received: 0,
    matched: 0,
    mismatched: 0,
    first_mismatch: -1,
  }
}

///|
pub fn Checker::check(self : Checker, block : @pcm.StereoBlock) -> Unit {
  for frame in 0..<block.frames() {
    let left = block.left(frame)
    let right = block.right(frame)
    if !self.locked && left == 0 && right == 0 {
      self.silent_frames += 1
    } else if left == pattern_left(self.next) &&
      right == pattern_right(self.next) {
      self.locked = true
      self.next += 1
      self.matched += 1
    } else {
      if self.first_mismatch < 0 {
        self.first_mismatch = self.received
      }
      self.mismatched += 1
      if self.locked {
        self.next += 1
      }
    }
    self.received += 1
  }
}

///|
/// The signal arrived and every frame since matched.
pub fn Checker::passed(self : Checker) -> Bool {
  self.locked && self.mismatched == 0
}

///|
/// Silent frames received before the signal: the loop's latency.
pub fn Checker::silent_frames(self : Checker) -> Int64 {
  self.silent_frames
}

///|
pub fn Checker::matched(self : Checker) -> Int64 {
  self.matched
}

///|
pub fn Checker::mismatched(self : Checker) -> Int64 {
  self.mismatched
}

///|
/// Index among received frames of the first wrong one, or -1.
pub fn Checker::first_mismatch(self : Checker) -> Int64 {
  self.first_mismatch
}
