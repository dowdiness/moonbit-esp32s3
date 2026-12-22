// I2S output check without DSP: a 440 Hz sine at 5% of full scale, computed
// once at startup into a table and copied into each block. Any noise, wrong
// pitch or dropout therefore comes from the transfer or the wiring.

///|
const SAMPLE_RATE : Int32 = 48000

///|
const BLOCK_FRAMES : Int32 = 128

///|
const TONE_HZ : Double = 440.0

///|
/// 5% of full scale: quiet on a small speaker.
const AMPLITUDE : Double = 0.05

///|
/// 1200 frames hold exactly 11 periods of 440 Hz at 48 kHz, so the table
/// loops without a seam.
const TABLE_FRAMES : Int32 = 1200

///|
fn tone_table() -> FixedArray[Int16] {
  FixedArray::makei(TABLE_FRAMES, frame => {
    let turns = TONE_HZ * frame.to_double() / SAMPLE_RATE.to_double()
    @pcm.from_double(AMPLITUDE * @math.sin(2.0 * @math.PI * turns))
  })
}

///|
fn main {
  let config = @i2s.OutputConfig(
    sample_rate=SAMPLE_RATE,
    block_frames=BLOCK_FRAMES,
    pins=@board.amplifier_pins,
  ) catch {
    error => abort("\{error}")
  }
  let table = tone_table()
  let mut position = 0
  let copy_tone = @audiobench.Step("copy", block => {
    for frame in 0..<block.frame_count() {
      block.set_mono(frame, table[position])
      position = if position + 1 == TABLE_FRAMES { 0 } else { position + 1 }
    }
  })
  println("audio tone 440 Hz table: \{config}")
  play(config, copy_tone) catch {
    error => abort("\{error}")
  }
}

///|
fn play(
  config : @i2s.OutputConfig,
  copy_tone : @audiobench.Step,
) -> Unit raise @i2s.ChannelError {
  let output = @i2s.Output::open(config)
  defer output.close()
  @audiobench.stream(output, steps=[copy_tone])
}
