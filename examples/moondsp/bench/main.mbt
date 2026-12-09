// Real-time cost of moondsp on the ESP32-S3: five sine renderers at each
// sample rate and block size, 5 report windows (about 5 s) each, then close.
// Every run starts and closes the I2S output.
//
// - `block_sine`: moondsp's Oscillator::process, as the Pico 2 knob synth's
//   first version.
// - `glide_sine`: ParamSmoother + Oscillator::tick per sample, as its current
//   version; the target alternates 440/880 Hz every window.
// - `float_sinf`: not moondsp. A single-precision sine with core's
//   `@math.sinf`.
// - `poly_double` and `poly_float`: not moondsp. The same degree-9
//   polynomial sine evaluated in Double (software on this chip) and in Float
//   (hardware FPU): the cost of the precision alone.

///|
const WINDOWS_PER_RUN : Int32 = 5

///|
priv struct AudioFormat {
  sample_rate : Int32
  block_frames : Int32
}

///|
let formats : FixedArray[AudioFormat] = [
  { sample_rate: 48000, block_frames: 128, },
  { sample_rate: 48000, block_frames: 64, },
  { sample_rate: 48000, block_frames: 256, },
  { sample_rate: 44100, block_frames: 64, },
  { sample_rate: 44100, block_frames: 128, },
  { sample_rate: 44100, block_frames: 256, },
  { sample_rate: 22050, block_frames: 256, },
]

///|
priv enum Renderer {
  BlockSine
  GlideSine
  FloatSinf
  PolyDouble
  PolyFloat
}

///|
fn Renderer::name(self : Renderer) -> String {
  match self {
    BlockSine => "block_sine"
    GlideSine => "glide_sine"
    FloatSinf => "float_sinf"
    PolyDouble => "poly_double"
    PolyFloat => "poly_float"
  }
}

///|
const TWO_PI_FLOAT : Float = 6.2831855

///|
const PI_FLOAT : Float = 3.1415927

///|
const HALF_PI_FLOAT : Float = 1.5707964

///|
const PI_DOUBLE : Double = 3.141592653589793

///|
const HALF_PI_DOUBLE : Double = 1.5707963267948966

///|
const FLOAT_GAIN : Float = 0.05

///|
/// `sin(2π · phase)` for `phase` in [0, 1): the argument folded into
/// [-π/2, π/2] and a degree-9 Taylor polynomial (error below 4e-6).
fn poly_sin_double(phase : Double) -> Double {
  // sin(2π · phase) = -sin(x) with x = 2π · phase - π in [-π, π).
  let mut x = 2.0 * PI_DOUBLE * phase - PI_DOUBLE
  if x > HALF_PI_DOUBLE {
    x = PI_DOUBLE - x
  } else if x < -HALF_PI_DOUBLE {
    x = -PI_DOUBLE - x
  }
  let x2 = x * x
  -(x *
  (
    1.0 +
    x2 *
    (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 / 362880.0)))
  ))
}

///|
/// `poly_sin_double` in single precision, operation for operation.
fn poly_sin_float(phase : Float) -> Float {
  let mut x = TWO_PI_FLOAT * phase - PI_FLOAT
  if x > HALF_PI_FLOAT {
    x = PI_FLOAT - x
  } else if x < -HALF_PI_FLOAT {
    x = -PI_FLOAT - x
  }
  let x2 = x * x
  let c3 : Float = -1.0 / 6.0
  let c5 : Float = 1.0 / 120.0
  let c7 : Float = -1.0 / 5040.0
  let c9 : Float = 1.0 / 362880.0
  -(x * (1.0 + x2 * (c3 + x2 * (c5 + x2 * (c7 + x2 * c9)))))
}

///|
/// A single-precision sine oscillator: phase accumulator and `sine`.
priv struct FloatOscillator {
  samples : FixedArray[Float]
  increment : Float
  sine : (Float) -> Float
  mut phase : Float
}

///|
fn FloatOscillator::FloatOscillator(
  frames : Int32,
  freq_hz : Double,
  sample_rate : Int32,
  sine : (Float) -> Float,
) -> FloatOscillator {
  {
    samples: FixedArray::make(frames, 0),
    increment: Float::from_double(freq_hz / sample_rate.to_double()),
    sine,
    phase: 0,
  }
}

///|
fn FloatOscillator::render(self : FloatOscillator) -> Unit {
  let sine = self.sine
  for frame in 0..<self.samples.length() {
    self.samples[frame] = sine(self.phase)
    self.phase = self.phase + self.increment
    if self.phase >= 1.0 {
      self.phase = self.phase - 1.0
    }
  }
}

///|
fn FloatOscillator::write(
  self : FloatOscillator,
  block : @pcm.StereoBlock,
) -> Unit {
  for frame in 0..<block.frame_count() {
    block.set_mono(frame, @pcm.from_float(FLOAT_GAIN * self.samples[frame]))
  }
}

///|
/// `FloatOscillator` in double precision with `poly_sin_double`.
priv struct DoubleOscillator {
  samples : FixedArray[Double]
  increment : Double
  mut phase : Double
}

///|
fn DoubleOscillator::render(self : DoubleOscillator) -> Unit {
  for frame in 0..<self.samples.length() {
    self.samples[frame] = poly_sin_double(self.phase)
    self.phase = self.phase + self.increment
    if self.phase >= 1.0 {
      self.phase = self.phase - 1.0
    }
  }
}

///|
fn DoubleOscillator::write(
  self : DoubleOscillator,
  block : @pcm.StereoBlock,
) -> Unit {
  for frame in 0..<block.frame_count() {
    block.set_mono(frame, @pcm.from_double(@tone.GAIN * self.samples[frame]))
  }
}

///|
fn blocks_per_second(config : @i2s.Config) -> Int32 {
  (config.sample_rate.to_double() / config.block_frames.to_double())
  .round()
  .to_int()
  .max(1)
}

///|
/// The fill function for `renderer`, timing its render and convert steps.
fn fill_for(
  renderer : Renderer,
  config : @i2s.Config,
  render : @perf.LatencyTracker,
  convert : @perf.LatencyTracker,
) -> (@pcm.StereoBlock) -> Unit {
  let frames = config.block_frames
  let rate = config.sample_rate
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(rate.to_double()),
    block_size=frames,
  ) catch {
    error => abort("\{error}")
  }
  match renderer {
    BlockSine => {
      let sine = @tone.BlockSine(context, 440.0)
      block => {
        let start = @esp.uptime_us()
        sine.render()
        render.record_us(@esp.uptime_us() - start)
        let start = @esp.uptime_us()
        @tone.write_mono(block, sine.buffer(), @tone.GAIN)
        convert.record_us(@esp.uptime_us() - start)
      }
    }
    GlideSine => {
      let sine = @tone.GlideSine(context, 440.0)
      let window = blocks_per_second(config)
      let mut blocks = 0
      block => {
        if blocks % window == 0 {
          sine.retarget(if blocks / window % 2 == 0 { 880.0 } else { 440.0 })
        }
        blocks += 1
        let start = @esp.uptime_us()
        sine.render()
        render.record_us(@esp.uptime_us() - start)
        let start = @esp.uptime_us()
        @tone.write_mono(block, sine.buffer(), @tone.GAIN)
        convert.record_us(@esp.uptime_us() - start)
      }
    }
    FloatSinf =>
      float_fill(
        FloatOscillator(frames, 440.0, rate, x => @math.sinf(TWO_PI_FLOAT * x)),
        render,
        convert,
      )
    PolyFloat =>
      float_fill(
        FloatOscillator(frames, 440.0, rate, poly_sin_float),
        render,
        convert,
      )
    PolyDouble => {
      let sine : DoubleOscillator = {
        samples: FixedArray::make(frames, 0),
        increment: 440.0 / rate.to_double(),
        phase: 0,
      }
      block => {
        let start = @esp.uptime_us()
        sine.render()
        render.record_us(@esp.uptime_us() - start)
        let start = @esp.uptime_us()
        sine.write(block)
        convert.record_us(@esp.uptime_us() - start)
      }
    }
  }
}

///|
fn float_fill(
  sine : FloatOscillator,
  render : @perf.LatencyTracker,
  convert : @perf.LatencyTracker,
) -> (@pcm.StereoBlock) -> Unit {
  block => {
    let start = @esp.uptime_us()
    sine.render()
    render.record_us(@esp.uptime_us() - start)
    let start = @esp.uptime_us()
    sine.write(block)
    convert.record_us(@esp.uptime_us() - start)
  }
}

///|
fn run_one(renderer : Renderer, format : AudioFormat) -> Unit raise {
  let config = @i2s.Config(
    sample_rate=format.sample_rate,
    block_frames=format.block_frames,
    pins=@board.max98357a_pins,
  )
  let budget_us = config.block_duration_us().floor().to_int64()
  let render = @perf.LatencyTracker(budget_us~)
  let convert = @perf.LatencyTracker(budget_us~)
  let fill = fill_for(renderer, config, render, convert)
  println("audio bench \{renderer.name()}: \{config}")
  @i2s.Output::with_output(config, output => {
    @playback.run(
      output,
      fill~,
      stages=[
        { name: "render", tracker: render, },
        { name: "convert", tracker: convert, },
      ],
      limit=Windows(WINDOWS_PER_RUN),
    )
  })
}

///|
fn main {
  for format in formats {
    for renderer in [BlockSine, GlideSine, FloatSinf, PolyDouble, PolyFloat] {
      run_one(renderer, format) catch {
        error => abort("\{error}")
      }
    }
  }
  println("bench done")
}
