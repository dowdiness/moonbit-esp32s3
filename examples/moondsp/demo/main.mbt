// moondsp through the MAX98357A: a 16-second loop of vibrato, waveform
// changes, a chord and a filtered arpeggio (tone/demo.mbt), at 48 kHz in
// 128-frame blocks, with the playback loop's report once a second.

///|
const SAMPLE_RATE : Int32 = 48000

///|
const BLOCK_FRAMES : Int32 = 128

///|
fn main {
  let config = @i2s.Config(
    sample_rate=SAMPLE_RATE,
    block_frames=BLOCK_FRAMES,
    pins=@board.max98357a_pins,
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
  let budget_us = config.block_duration_us().floor().to_int64()
  let render = @perf.LatencyTracker(budget_us~)
  let convert = @perf.LatencyTracker(budget_us~)
  let fill = (block : @pcm.StereoBlock) => {
    let start = @esp.uptime_us()
    demo.render()
    render.record_us(@esp.uptime_us() - start)
    let start = @esp.uptime_us()
    @tone.write_mono(block, demo.buffer(), @tone.GAIN)
    convert.record_us(@esp.uptime_us() - start)
  }
  println(
    "demo: a 16 s loop of 0-4 s vibrato, 4-8 s waveforms (sine, triangle, saw, square), 8-12 s chord, 12-16 s filtered arpeggio",
  )
  println("audio moondsp demo: \{config}")
  @i2s.Output::with_output(config, output => {
    @audiobench.run(output, fill~, stages=[
      { name: "render", tracker: render, },
      { name: "convert", tracker: convert, },
    ])
  }) catch {
    error => abort("\{error}")
  }
}
