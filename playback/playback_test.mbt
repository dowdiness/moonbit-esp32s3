///|
test "prop: a report window is the whole number of blocks nearest one second" {
  @qc.quick_check_fn(
    (input : (UInt32, UInt16)) => {
      let sample_rate = (input.0 % 200_000U).reinterpret_as_int() + 1
      let block_frames = input.1.to_int() % 1023 + 1
      let config = @i2s.Config(sample_rate~, block_frames~, pins={
        bclk: 7,
        ws: 8,
        dout: 9,
      }) catch {
        _ => return false
      }
      let blocks = @playback.window_blocks(config)
      let error = (blocks * block_frames - sample_rate).abs()
      blocks >= 1 && (blocks == 1 || error * 2 <= block_frames)
    },
    max_success=2000,
  )
}
