// moondsp through the MAX98357A: a 16-second loop of vibrato, waveform
// changes, a chord and a filtered arpeggio (tone/demo.mbt), at 48 kHz in
// 128-frame blocks, with the playback loop's report once a second.

///|
const SAMPLE_RATE : Int32 = 48000

///|
const BLOCK_FRAMES : Int32 = 128

///|
fn main {
  let config = @i2s.OutputConfig(
    sample_rate=SAMPLE_RATE,
    block_frames=BLOCK_FRAMES,
    pins=@board.amplifier_pins,
  ) catch {
    error => abort("\{error}")
  }
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(SAMPLE_RATE.to_double()),
    block_size=BLOCK_FRAMES,
  ) catch {
    error => abort("\{error}")
  }
  let demo = @tone.Demo(context)
  println(
    "demo: a 16 s loop of 0-4 s vibrato, 4-8 s waveforms (sine, triangle, saw, square), 8-12 s chord, 12-16 s filtered arpeggio",
  )
  println("audio moondsp demo: \{config}")
  play(config, demo) catch {
    error => abort("\{error}")
  }
}

///|
fn play(
  config : @i2s.OutputConfig,
  demo : @tone.Demo,
) -> Unit raise @i2s.ChannelError {
  let output = @i2s.Output::open(config)
  defer output.close()
  @audiobench.stream(output, steps=[
    Step("render", _ => demo.render()),
    Step("convert", block => @tone.write_mono(block, demo.buffer(), @tone.GAIN)),
  ])
}
