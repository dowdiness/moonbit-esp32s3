///|
/// Volume, for a small speaker on a MAX98357A at its default 9 dB.
const VOLUME : Float = 0.3

///|
/// Plays the reply, one block of the session at a time.
priv struct Speaker {
  output : @i2s.Output
  /// Reused for every block.
  stereo : @pcm.StereoBlock
  /// When everything given to it so far will have been played.
  mut silent_from : @time.Instant
}

///|
fn speaker_config() -> @i2s.OutputConfig raise @i2s.ConfigError {
  @i2s.OutputConfig(
    sample_rate=@live_api.REPLY_SAMPLE_RATE,
    block_frames=@live_api.REPLY_BLOCK_FRAMES,
    pins=@board.amplifier_pins,
    port=0,
  )
}

///|
fn Speaker::Speaker(output : @i2s.Output) -> Speaker {
  {
    output,
    stereo: @pcm.StereoBlock(frames=output.config.block_frames),
    silent_from: @esp.now(),
  }
}

///|
/// Waits until the DMA ring has room, which paces the reply.
fn Speaker::play(
  self : Speaker,
  voice : @pcm.MonoBlock,
) -> Unit raise @i2s.ChannelError {
  voice.copy_to_stereo(self.stereo, gain=VOLUME)
  self.output.write(self.stereo)
  self.silent_from = @esp.now().later_by(self.output.config.ring_duration())
}

///|
fn Speaker::is_silent(self : Speaker) -> Bool {
  @esp.now() >= self.silent_from
}

///|
fn Speaker::wait_until_silent(self : Speaker) -> Unit {
  let now = @esp.now()
  if self.silent_from > now {
    @esp.sleep(self.silent_from.since(now))
  }
}
