///|
fn context(frames : Int32) -> @dsp.DspContext {
  @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=frames) catch {
    error => abort("\{error}")
  }
}

///|
fn samples(buffer : @dsp.AudioBuffer) -> Array[Double] {
  Array::makei(buffer.length(), i => buffer.get(i))
}

///|
test "prop: write_mono puts the converted, scaled sample on both channels" {
  @qc.quick_check_fn((input : (Array[Double], Double)) => {
    guard input.0.length() > 0 else { true }
    // Samples and gain spread over -2.0..2.0, so some clip.
    let samples = input.0.map(x => 4.0 * x - 2.0)
    let gain = 4.0 * input.1 - 2.0
    let block = @pcm.StereoBlock(frames=samples.length())
    @tone.write_mono(
      block,
      @dsp.AudioBuffer::adopt(FixedArray::from_array(samples)),
      gain,
    )
    samples
    .mapi((i, x) => (i, @pcm.from_double(gain * x)))
    .all(pair => {
      let (i, expected) = pair
      block.left(i) == expected && block.right(i) == expected
    })
  })
}

///|
test "prop: a block sine rendered in two blocks equals one block twice as long" {
  @qc.quick_check_fn((input : (UInt16, UInt16)) => {
    let frames = input.0.to_int() % 256 + 1
    let freq_hz = (input.1.to_int() % 20_000 + 20).to_double()
    let long = @tone.BlockSine(context(2 * frames), freq_hz)
    long.render()
    let short = @tone.BlockSine(context(frames), freq_hz)
    short.render()
    let first = samples(short.buffer())
    short.render()
    first + samples(short.buffer()) == samples(long.buffer())
  })
}

///|
test "a gliding sine moves toward its new pitch" {
  let crossings = (xs : Array[Double]) => {
    let mut count = 0
    for i in 1..<xs.length() {
      if (xs[i - 1] < 0.0) != (xs[i] < 0.0) {
        count += 1
      }
    }
    count
  }
  // 0.1 s blocks: 440 Hz crosses zero 88 times in one, 880 Hz 176 times.
  let sine = @tone.GlideSine(context(4800), 440.0)
  sine.render()
  let at_440 = crossings(samples(sine.buffer()))
  sine.retarget(880.0)
  // The first block after the retarget glides (20 ms time constant); by the
  // second the pitch has arrived.
  sine.render()
  let gliding = crossings(samples(sine.buffer()))
  sine.render()
  let at_880 = crossings(samples(sine.buffer()))
  assert_true(at_440 >= 87 && at_440 <= 89)
  assert_true(gliding > at_440 + 30 && gliding < at_880)
  assert_true(at_880 >= 175 && at_880 <= 177)
}

///|
test "prop: the demo loops every 16 s through four 4 s sections" {
  let order : Array[@tone.Section] = [Vibrato, Waveforms, Chord, Arpeggio]
  @qc.quick_check_fn(
    (input : (UInt32, UInt16)) => {
      let seconds = (input.0 % 16_000U).reinterpret_as_int().to_double() /
        1000.0
      let loops = (input.1.to_int() % 1000).to_double()
      let section = @tone.section_at(seconds + 16.0 * loops)
      section == order[(seconds / 4.0).floor().to_int()]
    },
    max_success=2000,
  )
}

///|
test "the demo renders a whole loop within full scale and without NaN" {
  let demo = @tone.Demo(context(128))
  // 16 s at 48 kHz in 128-frame blocks, plus a block into the next loop.
  let blocks = 16 * 48000 / 128 + 1
  let mut peak = 0.0
  let sections = []
  for _ in 0..<blocks {
    let section = @tone.section_at(demo.seconds())
    if sections.last() != Some(section) {
      sections.push(section)
    }
    demo.render()
    for x in samples(demo.buffer()) {
      assert_true(@dsp.is_finite(x))
      peak = peak.max(x.abs())
    }
  }
  assert_eq(sections, [Vibrato, Waveforms, Chord, Arpeggio, Vibrato])
  // Resonance lifts the filtered saw above 1.0; at `GAIN` it still stays
  // well below full scale.
  assert_true(peak > 0.5 && peak * @tone.GAIN < 0.2)
}
