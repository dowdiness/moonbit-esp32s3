///|
/// Records the user's voice, 20 ms at a time: one message to the server.
priv struct Microphone {
  input : @i2s.Input
  /// Reused for every recording.
  voice : @pcm.MonoBlock
}

///|
fn microphone_config() -> @i2s.InputConfig raise @i2s.ConfigError {
  @i2s.InputConfig(
    sample_rate=@live_api.VOICE_SAMPLE_RATE,
    block_frames=@live_api.VOICE_SAMPLE_RATE / 50,
    pins=@board.microphone_pins,
    port=1,
  )
}

///|
fn Microphone::Microphone(input : @i2s.Input) -> Microphone {
  { input, voice: @pcm.MonoBlock(frames=input.config.block_frames), }
}

///|
/// The next 20 ms, which this waits for. The block is valid until the next call.
fn Microphone::record(
  self : Microphone,
) -> @pcm.MonoBlock raise @i2s.ChannelError {
  self.input.read(into=self.voice)
  self.voice
}

///|
/// The microphone never stops: what it heard while nobody read is not for the
/// next recording.
fn Microphone::start_from_now(
  self : Microphone,
) -> Unit raise @i2s.ChannelError {
  self.input.skip_to_now()
}
