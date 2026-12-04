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
  let config = @i2s.Config(
    sample_rate=SAMPLE_RATE,
    block_frames=BLOCK_FRAMES,
    pins=@board.max98357a,
  ) catch {
    error => abort("\{error}")
  }
  let table = tone_table()
  let mut position = 0
  let fill = (block : @pcm.StereoBlock) => {
    for frame in 0..<block.frames() {
      block.set_mono(frame, table[position])
      position = if position + 1 == TABLE_FRAMES { 0 } else { position + 1 }
    }
  }
  @playback.print_config(config, "tone 440 Hz table")
  let output = config.open().start() catch { error => abort("\{error}") }
  @playback.run(output, config.new_block(), fill~) catch {
    error => abort("\{error}")
  }
}
