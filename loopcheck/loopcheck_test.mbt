///|
/// `silence` silent frames, then the test signal, `frames` frames in all, as
/// interleaved samples.
fn stream(silence : Int32, frames : Int32) -> Array[Int16] {
  let samples : Array[Int16] = []
  for n in 0..<frames {
    if n < silence {
      samples.push(0)
      samples.push(0)
    } else {
      let frame = (n - silence).to_int64()
      samples.push(@loopcheck.pattern_left(frame))
      samples.push(@loopcheck.pattern_right(frame))
    }
  }
  samples
}

///|
/// Feed interleaved `samples` to a new checker in blocks of `block_frames`;
/// a last partial block is cut off, as a receiver would never deliver it.
fn check(samples : Array[Int16], block_frames : Int32) -> @loopcheck.Checker {
  let checker = @loopcheck.Checker()
  let block = @pcm.StereoBlock(block_frames)
  for start = 0
      start + 2 * block_frames <= samples.length()
      start = start + 2 * block_frames {
    for frame in 0..<block_frames {
      block.set(
        frame,
        left=samples[start + 2 * frame],
        right=samples[start + 2 * frame + 1],
      )
    }
    checker.check(block)
  }
  checker
}

///|
fn small(bits : UInt32, limit : UInt32) -> Int32 {
  (bits % limit).reinterpret_as_int()
}

///|
test "prop: the signal after any silence, in any block size, passes" {
  @qc.quick_check_fn(
    (input : (UInt32, UInt32, UInt32)) => {
      let block_frames = small(input.0, 200) + 1
      let silence = small(input.1, 1000)
      let frames = (silence + small(input.2, 3000) + 1) /
        block_frames *
        block_frames
      let checker = check(stream(silence, frames), block_frames)
      if frames > silence {
        checker.passed() &&
        checker.silent_frames() == silence.to_int64() &&
        checker.matched() == (frames - silence).to_int64() &&
        checker.first_mismatch() == -1
      } else {
        !checker.passed() && checker.silent_frames() == frames.to_int64()
      }
    },
    max_success=300,
  )
}

///|
test "prop: a flipped bit, lost frames, a repeated frame or swapped channels fail" {
  @qc.quick_check_fn(
    (input : ((UInt32, UInt32, UInt32), (UInt32, UInt32, UInt32))) => {
      let (
        (block_bits, silence_bits, kind_bits),
        (at_bits, bit_bits, length_bits),
      ) = input
      let block_frames = small(block_bits, 64) + 1
      let silence = small(silence_bits, 500)
      // Enough frames for the damage, the frames after it and a whole block.
      let frames = silence + 400 + block_frames
      let at = small(at_bits, (silence + 200).reinterpret_as_uint())
      let samples = stream(silence, frames)
      match kind_bits % 4 {
        0 => {
          let index = 2 * at + small(bit_bits, 2)
          samples[index] = Int16::from_int(
            samples[index].to_int() ^ (1 << small(bit_bits >> 1, 16)),
          )
        }
        1 => {
          let lost = small(length_bits, 100) + 1
          for _ in 0..<(2 * lost) {
            samples.remove(2 * at) |> ignore
          }
        }
        2 => {
          samples.insert(2 * at, samples[2 * at + 1])
          samples.insert(2 * at, samples[2 * at + 1])
        }
        _ => {
          let left = samples[2 * at]
          samples[2 * at] = samples[2 * at + 1]
          samples[2 * at + 1] = left
        }
      }
      let damaged_silence = at < silence && kind_bits % 4 >= 1
      let checker = check(samples, block_frames)
      // Losing, repeating or swapping silent frames changes nothing.
      damaged_silence || !checker.passed()
    },
    max_success=1000,
  )
}
