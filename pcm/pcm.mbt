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

///|
/// A fixed-size buffer of 16-bit mono PCM: what a microphone records and a
/// voice service sends.
#derive(Debug, Eq)
pub struct MonoBlock {
  priv samples : FixedArray[Int16]
}

///|
/// `frames` frames of silence.
pub fn MonoBlock::MonoBlock(frames~ : Int32) -> MonoBlock {
  guard frames > 0 else { abort("MonoBlock: \{frames} frames") }
  { samples: FixedArray::make(frames, 0), }
}

///|
pub fn MonoBlock::frame_count(self : MonoBlock) -> Int32 {
  self.samples.length()
}

///|
/// The samples themselves, for audio drivers to read or fill.
pub fn MonoBlock::samples(self : MonoBlock) -> FixedArray[Int16] {
  self.samples
}

///|
/// Root mean square level from 0.0 (silence) to 1.0 (full scale). A full-scale
/// sine is about 0.707.
pub fn MonoBlock::rms(self : MonoBlock) -> Float {
  // Integers until the end: exact, and the chip has no Double FPU.
  let mut sum_of_squares = 0L
  for sample in self.samples {
    let sample = sample.to_int()
    sum_of_squares += (sample * sample).to_int64()
  }
  let mean = sum_of_squares.to_double() / self.frame_count().to_double()
  let level = Float::from_double(mean.sqrt() / FULL_SCALE.to_double())
  // -32768 is one step beyond full scale.
  if level > 1.0 {
    1.0
  } else {
    level
  }
}

///|
/// Put this signal times `gain`, clipped at full scale, on both channels of
/// `stereo`, a block of as many frames.
pub fn MonoBlock::copy_to_stereo(
  self : MonoBlock,
  stereo : StereoBlock,
  gain~ : Float,
) -> Unit {
  guard stereo.frame_count() == self.frame_count() else {
    abort(
      "MonoBlock: \{self.frame_count()} frames into a block of \{stereo.frame_count()}",
    )
  }
  let scale = gain / Float::from_int(FULL_SCALE)
  for frame, sample in self.samples {
    stereo.set_mono(frame, from_float(Float::from_int(sample.to_int()) * scale))
  }
}
