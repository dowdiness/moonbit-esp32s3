// A 16-second loop of four sections that show the sound being shaped by the
// program: vibrato, waveform changes, a chord, and an enveloped, filtered
// arpeggio. Built only from moondsp's existing DSP blocks.

///|
/// For a small speaker on a MAX98357A at its default 9 dB.
pub const GAIN : Double = 0.05

///|
pub const SECTION_SECONDS : Int32 = 4

///|
#derive(Debug, Eq)
pub(all) enum Section {
  /// 440 Hz sine with 5 Hz vibrato of ±1% from a moondsp LFO, which moves
  /// the pitch once per block.
  Vibrato
  /// 220 Hz, a new waveform every second: sine, triangle, saw, square.
  Waveforms
  /// A major triad, A3 C#4 E4, of triangle waves: three sines would cost
  /// more than a 48 kHz block allows on the ESP32-S3.
  Chord
  /// A4 C#5 E5 A5 as saw notes every 150 ms with an ADSR envelope, through a
  /// low-pass filter whose cutoff rises from 400 Hz to 4 kHz.
  Arpeggio
}

///|
/// The section playing `seconds` into the loop.
pub fn section_at(seconds : Double) -> Section {
  let index = (seconds / SECTION_SECONDS.to_double()).floor().to_int() % 4
  match index {
    0 => Vibrato
    1 => Waveforms
    2 => Chord
    _ => Arpeggio
  }
}

///|
let waveforms : FixedArray[@dsp.Waveform] = [Sine, Triangle, Saw, Square]

///|
let chord_hz : FixedArray[Double] = [220.0, 277.18, 329.63]

///|
let arpeggio_hz : FixedArray[Double] = [440.0, 554.37, 659.26, 880.0]

///|
const NOTE_SECONDS : Double = 0.15

///|
const GATE_SECONDS : Double = 0.1

///|
pub struct Demo {
  priv context : @dsp.DspContext
  priv sample_rate : Double
  priv buffer : @dsp.AudioBuffer
  /// Samples rendered since the start.
  priv mut position : Int64
  priv voices : FixedArray[@dsp.Oscillator]
  priv vibrato_step : @dsp.PhaseStep
  priv lfo : @dsp.Oscillator
  /// The LFO's phase advance over one block.
  priv lfo_block_step : @dsp.PhaseStep
  priv wave_step : @dsp.PhaseStep
  priv chord_steps : FixedArray[@dsp.PhaseStep]
  priv note_steps : FixedArray[@dsp.PhaseStep]
  priv envelope : @dsp.Adsr
  priv filter : @dsp.Biquad
  priv q : @dsp.QFactor
}

///|
pub fn Demo::Demo(context : @dsp.DspContext) -> Demo {
  let rate = context.sample_rate()
  let step = hz => @dsp.PhaseStep::or_abort(hz, rate)
  let stage = seconds => @dsp.StageLength::or_abort(seconds, rate)
  {
    context,
    sample_rate: rate.hz(),
    buffer: context.make_buffer(),
    position: 0,
    voices: FixedArray::makei(3, _ => @dsp.Oscillator()),
    vibrato_step: step(440.0),
    lfo: @dsp.Oscillator(),
    lfo_block_step: step(5.0 * context.block_size().to_double()),
    wave_step: step(220.0),
    chord_steps: chord_hz.map(step),
    note_steps: arpeggio_hz.map(step),
    envelope: @dsp.Adsr(
      attack=stage(0.005),
      decay=stage(0.08),
      sustain=@dsp.SustainLevel::or_abort(0.3),
      release=stage(0.06),
    ),
    filter: @dsp.Biquad(),
    q: @dsp.QFactor::or_abort(1.0),
  }
}

///|
/// The block `render` filled, at full scale.
pub fn Demo::buffer(self : Demo) -> @dsp.AudioBuffer {
  self.buffer
}

///|
/// Seconds into the loop at the start of the next block.
pub fn Demo::seconds(self : Demo) -> Double {
  let loop_samples = (4 * SECTION_SECONDS).to_double() * self.sample_rate
  let position = self.position.to_double()
  (position - (position / loop_samples).floor() * loop_samples) /
  self.sample_rate
}

///|
/// Render the next block. The section is chosen per block, at the block's
/// first sample.
pub fn Demo::render(self : Demo) -> Unit {
  let seconds = self.seconds()
  match section_at(seconds) {
    Vibrato => self.render_vibrato()
    Waveforms => {
      let waveform = waveforms[seconds.floor().to_int() % 4]
      for frame in 0..<self.buffer.length() {
        self.buffer.set(
          frame,
          self.voices[0].tick_waveform(waveform~, step=self.wave_step),
        )
      }
    }
    Chord =>
      for frame in 0..<self.buffer.length() {
        let mut sum = 0.0
        for voice in 0..<3 {
          sum += self.voices[voice].tick_waveform(
            waveform=Triangle,
            step=self.chord_steps[voice],
          )
        }
        self.buffer.set(frame, sum / 3.0)
      }
    Arpeggio => self.render_arpeggio(seconds)
  }
  self.position += self.buffer.length().to_int64()
}

///|
fn Demo::render_vibrato(self : Demo) -> Unit {
  // A 5 Hz LFO changes little within a block of a few milliseconds, and a
  // second sine per sample would not fit the block's time budget.
  let depth = 0.01 * self.lfo.tick(step=self.lfo_block_step)
  let step = self.vibrato_step.scale(@dsp.FrequencyRatio::or_abort(1.0 + depth))
  for frame in 0..<self.buffer.length() {
    self.buffer.set(frame, self.voices[0].tick(step~))
  }
}

///|
fn Demo::render_arpeggio(self : Demo, seconds : Double) -> Unit {
  let section_seconds = seconds - 3.0 * SECTION_SECONDS.to_double()
  let progress = section_seconds / SECTION_SECONDS.to_double()
  // Exponential sweep: equal steps in pitch, 400 Hz to 4 kHz.
  let cutoff = 400.0 * @math.pow(10.0, progress)
  self.filter.update(
    LowPass,
    @dsp.CutoffFrequency::or_abort(cutoff, self.context.sample_rate()),
    self.q,
  )
  let note_samples = (NOTE_SECONDS * self.sample_rate).to_int()
  let gate_samples = (GATE_SECONDS * self.sample_rate).to_int()
  let section_start = (section_seconds * self.sample_rate).to_int()
  for frame in 0..<self.buffer.length() {
    let in_section = section_start + frame
    let in_note = in_section % note_samples
    if in_note == 0 {
      self.envelope.gate_on()
    } else if in_note == gate_samples {
      self.envelope.gate_off()
    }
    let note = in_section / note_samples % 4
    let saw = self.voices[0].tick_waveform(
      waveform=Saw,
      step=self.note_steps[note],
    )
    self.buffer.set(frame, self.filter.tick(self.envelope.tick() * saw))
  }
}
