///|
/// Any Double: often infinities, NaN or values near the ±1.0 boundary,
/// otherwise any bit pattern.
fn any_double(bits : UInt64) -> Double {
  match bits % 8UL {
    0UL => @double.infinity
    1UL => @double.neg_infinity
    2UL => @double.not_a_number
    3UL => ((bits >> 3) % 4001UL).to_double() / 1000.0 - 2.0
    _ => bits.reinterpret_as_double()
  }
}

///|
/// A Double in the open range (-1.0, 1.0).
fn in_range(bits : UInt64) -> Double {
  (bits >> 11).to_double() / 9007199254740992.0 * 2.0 - 1.0
}

///|
fn mostly_in_range(bits : UInt64) -> Double {
  if bits % 4UL == 0UL {
    any_double(bits >> 2)
  } else {
    in_range(bits)
  }
}

///|
fn any_float(bits : UInt64) -> Float {
  let double = mostly_in_range(bits)
  if double.is_nan() || double.is_inf() {
    Float::from_double(double)
  } else {
    Float::from_double(double.clamp(min=-4.0, max=4.0))
  }
}

///|
test "prop: from_double is within half a step of the scaled sample" {
  @qc.quick_check_fn(
    (bits : UInt64) => {
      let x = in_range(bits)
      let error = @pcm.from_double(x).to_double() -
        x * @pcm.FULL_SCALE.to_double()
      error.abs() <= 0.5
    },
    max_success=2000,
  )
}

///|
test "prop: from_double clips at ±1.0 and maps every NaN to 0" {
  @qc.quick_check_fn(
    (bits : UInt64) => {
      let x = any_double(bits)
      let sample = @pcm.from_double(x).to_int()
      if x.is_nan() {
        sample == 0
      } else if x >= 1.0 {
        sample == @pcm.FULL_SCALE
      } else if x <= -1.0 {
        sample == -@pcm.FULL_SCALE
      } else {
        sample.abs() <= @pcm.FULL_SCALE
      }
    },
    max_success=2000,
  )
}

///|
test "prop: from_double is odd and monotonic" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let x = mostly_in_range(input.0)
      let y = mostly_in_range(input.1)
      guard !x.is_nan() && !y.is_nan() else { true }
      let fx = @pcm.from_double(x).to_int()
      let fy = @pcm.from_double(y).to_int()
      @pcm.from_double(-x).to_int() == -fx && (x > y || fx <= fy)
    },
    max_success=2000,
  )
}

///|
test "prop: from_float clips like from_double and differs by at most one step" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let x = any_float(input.0)
      let y = any_float(input.1)
      let fx = @pcm.from_float(x).to_int()
      let expected = @pcm.from_double(x.to_double()).to_int()
      let close = if x.is_nan() {
        fx == 0
      } else if x >= 1.0 || x <= -1.0 {
        fx == expected
      } else {
        (fx - expected).abs() <= 1
      }
      let ordered = x.is_nan() ||
        y.is_nan() ||
        x > y ||
        fx <= @pcm.from_float(y).to_int()
      close && ordered
    },
    max_success=2000,
  )
}

///|
test "prop: a stereo block stores frame i at 2i (left) and 2i + 1 (right)" {
  @qc.quick_check_fn((input : (UInt16, Array[(Int32, Int16, Int16, Bool)])) => {
    let frames = input.0.to_int() % 64 + 1
    let block = @pcm.StereoBlock(frames~)
    let model : Array[Int16] = Array::make(2 * frames, 0)
    for write in input.1 {
      let (frame, left, right, mono) = write
      let frame = (frame % frames + frames) % frames
      if mono {
        block.set_mono(frame, left)
        model[2 * frame] = left
        model[2 * frame + 1] = left
      } else {
        block.set_frame(frame, left~, right~)
        model[2 * frame] = left
        model[2 * frame + 1] = right
      }
    }
    block.frame_count() == frames &&
    Array::from_fixed_array(block.interleaved_samples()) == model &&
    Array::makei(frames, i => (block.left(i), block.right(i))) ==
    Array::makei(frames, i => (model[2 * i], model[2 * i + 1]))
  })
}
