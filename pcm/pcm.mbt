// 16-bit PCM as I2S takes it.

///|
pub const FULL_SCALE : Int32 = 32767

///|
/// 1.5 × 2^52: adding it leaves the rounded integer in the low bits.
const DOUBLE_ROUND_BIAS : Double = 6755399441055744.0

///|
/// 1.5 × 2^23: adding it leaves 2^22 plus the rounded integer in the low 23
/// bits.
const FLOAT_ROUND_BIAS : Float = 12582912.0

///|
fn round_scaled_double(scaled : Double) -> Int32 {
  (scaled + DOUBLE_ROUND_BIAS).reinterpret_as_int64().to_int()
}

///|
fn round_scaled_float(scaled : Float) -> Int32 {
  ((scaled + FLOAT_ROUND_BIAS).reinterpret_as_int() & 0x7FFFFF) - 0x400000
}

///|
pub fn from_double(sample : Double) -> Int16 {
  if sample >= 1.0 {
    Int16::from_int(FULL_SCALE)
  } else if sample > -1.0 {
    Int16::from_int(round_scaled_double(sample * 32767.0))
  } else if sample <= -1.0 {
    Int16::from_int(-FULL_SCALE)
  } else {
    0
  }
}

///|
pub fn from_float(sample : Float) -> Int16 {
  if sample >= 1.0 {
    Int16::from_int(FULL_SCALE)
  } else if sample > -1.0 {
    Int16::from_int(round_scaled_float(sample * 32767.0))
  } else if sample <= -1.0 {
    Int16::from_int(-FULL_SCALE)
  } else {
    0
  }
}

///|
/// A fixed-size buffer of interleaved 16-bit stereo PCM frames.
pub struct StereoBlock {
  priv samples : FixedArray[Int16]
}

///|
pub fn StereoBlock::StereoBlock(frames~ : Int32) -> StereoBlock {
  guard frames > 0 else { abort("StereoBlock: \{frames} frames") }
  { samples: FixedArray::make(2 * frames, 0), }
}

///|
pub fn StereoBlock::frame_count(self : StereoBlock) -> Int32 {
  self.samples.length() / 2
}

///|
pub fn StereoBlock::set_frame(
  self : StereoBlock,
  frame : Int32,
  left~ : Int16,
  right~ : Int16,
) -> Unit {
  self.samples[2 * frame] = left
  self.samples[2 * frame + 1] = right
}

///|
pub fn StereoBlock::set_mono(
  self : StereoBlock,
  frame : Int32,
  sample : Int16,
) -> Unit {
  self.samples[2 * frame] = sample
  self.samples[2 * frame + 1] = sample
}

///|
pub fn StereoBlock::left(self : StereoBlock, frame : Int32) -> Int16 {
  self.samples[2 * frame]
}

///|
pub fn StereoBlock::right(self : StereoBlock, frame : Int32) -> Int16 {
  self.samples[2 * frame + 1]
}

///|
/// Interleaved `[L0, R0, L1, R1, ...]` samples for output drivers.
pub fn StereoBlock::interleaved_samples(
  self : StereoBlock,
) -> FixedArray[Int16] {
  self.samples
}
