// moondsp sound sources for the example programs, rendered a block at a time,
// and their conversion to 16-bit PCM. Pure MoonBit: host tests run it, and
// so does the firmware.

///|
pub fn write_mono(
  block : @pcm.StereoBlock,
  samples : @dsp.AudioBuffer,
  gain : Double,
) -> Unit {
  for frame in 0..<block.frame_count() {
    block.set_mono(frame, @pcm.from_double(gain * samples.get(frame)))
  }
}

///|
/// moondsp's sine oscillator, a whole block per `Oscillator::process` call:
/// the DSP of the Pico 2 knob synth's first version.
pub struct BlockSine {
  priv context : @dsp.DspContext
  priv buffer : @dsp.AudioBuffer
  priv oscillator : @dsp.Oscillator
  priv step : @dsp.PhaseStep
}

///|
pub fn BlockSine::BlockSine(
  context : @dsp.DspContext,
  freq_hz : Double,
) -> BlockSine {
  {
    context,
    buffer: context.make_buffer(),
    oscillator: @dsp.Oscillator(),
    step: @dsp.PhaseStep::or_abort(freq_hz, context.sample_rate()),
  }
}

///|
pub fn BlockSine::render(self : BlockSine) -> Unit {
  self.oscillator.process(
    context=self.context,
    output=self.buffer,
    step=self.step,
  )
}

///|
/// The block `render` filled.
pub fn BlockSine::buffer(self : BlockSine) -> @dsp.AudioBuffer {
  self.buffer
}

///|
/// A sine whose pitch glides toward each new target, smoothed per sample:
/// the DSP of the Pico 2 knob synth's current version.
pub struct GlideSine {
  priv sample_rate : @dsp.SampleRate
  priv buffer : @dsp.AudioBuffer
  priv oscillator : @dsp.Oscillator
  priv pitch : @dsp.ParamSmoother[@dsp.PhaseStep]
}

///|
/// Glide time constant, as in the Pico 2 knob synth.
const GLIDE_SECONDS : Double = 0.02

///|
pub fn GlideSine::GlideSine(
  context : @dsp.DspContext,
  freq_hz : Double,
) -> GlideSine {
  let sample_rate = context.sample_rate()
  {
    sample_rate,
    buffer: context.make_buffer(),
    oscillator: @dsp.Oscillator(),
    pitch: @dsp.ParamSmoother(
      @dsp.PhaseStep::or_abort(freq_hz, sample_rate),
      smoothing=@dsp.SmoothingTime::or_abort(GLIDE_SECONDS, sample_rate),
    ),
  }
}

///|
/// Glide toward `freq_hz` from the next sample on.
pub fn GlideSine::retarget(self : GlideSine, freq_hz : Double) -> Unit {
  self.pitch.set_target(@dsp.PhaseStep::or_abort(freq_hz, self.sample_rate))
}

///|
pub fn GlideSine::render(self : GlideSine) -> Unit {
  for frame in 0..<self.buffer.length() {
    self.buffer.set(frame, self.oscillator.tick(step=self.pitch.tick()))
  }
}

///|
pub fn GlideSine::buffer(self : GlideSine) -> @dsp.AudioBuffer {
  self.buffer
}
