///|
fn mono(samples : Array[Int16]) -> @pcm.MonoBlock {
  let block = @pcm.MonoBlock(frames=samples.length())
  for i, sample in samples {
    block.samples()[i] = sample
  }
  block
}

///|
fn to_stereo(block : @pcm.MonoBlock, gain~ : Float) -> @pcm.StereoBlock {
  let stereo = @pcm.StereoBlock(frames=block.frame_count())
  block.copy_to_stereo(stereo, gain~)
  stereo
}

///|
fn left_channel(block : @pcm.StereoBlock) -> Array[Int32] {
  Array::makei(block.frame_count(), i => block.left(i).to_int())
}

///|
fn close(actual : Float, expected : Double) -> Bool {
  (actual.to_double() - expected).abs() < 1.0e-4
}

///|
test "rms of silence is 0" {
  assert_eq(@pcm.MonoBlock(frames=320).rms(), 0.0)
}

///|
test "rms of a constant is its magnitude" {
  assert_true(close(mono(Array::make(320, 16384)).rms(), 16384.0 / 32767.0))
  assert_true(close(mono(Array::make(320, -16384)).rms(), 16384.0 / 32767.0))
  assert_eq(mono(Array::make(320, 32767)).rms(), 1.0)
  assert_eq(mono(Array::make(320, -32768)).rms(), 1.0)
}

///|
test "rms of a whole-period sine is its amplitude over sqrt 2" {
  // 1 kHz at 16 kHz: 20 periods in 320 frames.
  let sine = Array::makei(320, i => {
    @pcm.from_double(0.5 * @math.sin(2.0 * @math.PI * i.to_double() / 16.0))
  })
  assert_true(close(mono(sine).rms(), 0.5 / 2.0.sqrt()))
}

///|
test "gain scales and clips at full scale" {
  let block = mono([0, 1000, -1000, 20000, -20000, 32767, -32768])
  assert_eq(left_channel(to_stereo(block, gain=0.5)), [
    0, 500, -500, 10000, -10000, 16384, -16384,
  ])
  assert_eq(left_channel(to_stereo(block, gain=2.0)), [
    0, 2000, -2000, 32767, -32767, 32767, -32767,
  ])
  assert_eq(left_channel(to_stereo(block, gain=0.0)), Array::make(7, 0))
}

///|
test "prop: unity gain copies each sample to both channels" {
  @qc.quick_check_fn(
    (samples : Array[Int16]) => {
      guard samples.length() > 0 else { true }
      let stereo = to_stereo(mono(samples), gain=1.0)
      samples
      .mapi((i, sample) => {
        // -32768 clips to -32767, as from_float does.
        let expected = sample.to_int().max(-@pcm.FULL_SCALE)
        stereo.left(i).to_int() == expected &&
        stereo.right(i).to_int() == expected
      })
      .all(ok => ok)
    },
    max_success=500,
  )
}
