// A test signal generator for I2S loopback and a matching verifier for what
// comes back.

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
/// Generates consecutive blocks of the deterministic stereo loopback pattern.
pub struct PatternGenerator {
  priv mut next_frame : Int64
}

///|
pub fn PatternGenerator::PatternGenerator() -> PatternGenerator {
  { next_frame: 0L, }
}

///|
/// Fill `block` with the next `block.frame_count()` frames of the test signal.
pub fn PatternGenerator::fill(
  self : PatternGenerator,
  block : @pcm.StereoBlock,
) -> Unit {
  let first_frame = self.next_frame
  let count = block.frame_count()
  for frame in 0..<count {
    let n = first_frame + frame.to_int64()
    block.set_frame(frame, left=pattern_left(n), right=pattern_right(n))
  }
  self.next_frame = first_frame + count.to_int64()
}

///|
/// Compares received frames with the test signal: leading silence until the
/// signal's first frame, then every frame of the signal in order.
pub struct LoopbackVerifier {
  priv mut latency_frames : Int64
  priv mut locked : Bool
  priv mut next_frame : Int64
  priv mut received_frames : Int64
  priv mut matched_frames : Int64
  priv mut mismatched_frames : Int64
  priv mut first_mismatch_frame : Int64?
}

///|
pub fn LoopbackVerifier::LoopbackVerifier() -> LoopbackVerifier {
  {
    latency_frames: 0L,
    locked: false,
    next_frame: 0L,
    received_frames: 0L,
    matched_frames: 0L,
    mismatched_frames: 0L,
    first_mismatch_frame: None,
  }
}

///|
pub fn LoopbackVerifier::verify(
  self : LoopbackVerifier,
  block : @pcm.StereoBlock,
) -> Unit {
  for frame in 0..<block.frame_count() {
    let left = block.left(frame)
    let right = block.right(frame)
    if !self.locked && left == 0 && right == 0 {
      self.latency_frames += 1L
    } else if left == pattern_left(self.next_frame) &&
      right == pattern_right(self.next_frame) {
      self.locked = true
      self.next_frame += 1L
      self.matched_frames += 1L
    } else {
      if self.first_mismatch_frame is None {
        self.first_mismatch_frame = Some(self.received_frames)
      }
      self.mismatched_frames += 1L
      if self.locked {
        self.next_frame += 1L
      }
    }
    self.received_frames += 1L
  }
}

///|
/// The signal arrived and every frame since matched.
pub fn LoopbackVerifier::passed(self : LoopbackVerifier) -> Bool {
  self.locked && self.mismatched_frames == 0L
}

///|
/// Silent frames received before the signal: the loop's latency.
pub fn LoopbackVerifier::latency_frames(self : LoopbackVerifier) -> Int64 {
  self.latency_frames
}

///|
pub fn LoopbackVerifier::matched_frames(self : LoopbackVerifier) -> Int64 {
  self.matched_frames
}

///|
pub fn LoopbackVerifier::mismatched_frames(self : LoopbackVerifier) -> Int64 {
  self.mismatched_frames
}

///|
/// Index among received frames of the first wrong one, or `None`.
pub fn LoopbackVerifier::first_mismatch_frame(
  self : LoopbackVerifier,
) -> Int64? {
  self.first_mismatch_frame
}

///|
pub impl Show for LoopbackVerifier with fn output(self, logger) {
  let first = match self.first_mismatch_frame {
    Some(frame) => frame.to_string()
    None => "none"
  }
  logger.write_string(
    "latency_frames=\{self.latency_frames} matched=\{self.matched_frames} mismatched=\{self.mismatched_frames} first_mismatch=\{first}",
  )
}
