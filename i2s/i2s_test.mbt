///|
/// An Int near `low..=high`: mostly inside, often just outside, sometimes
/// anything.
fn around(bits : Int32, low : Int32, high : Int32) -> Int32 {
  let span = high - low + 5
  match (bits % 8 + 8) % 8 {
    0 => bits
    _ => low - 2 + (bits / 8 % span + span) % span
  }
}

///|
/// The error `Config` must raise for these values, or `None`.
fn expected_error(
  sample_rate : Int32,
  block_frames : Int32,
  pins : @i2s.Pins,
  port : Int32,
  dma_blocks : Int32,
) -> @i2s.ConfigError? {
  if port != 0 && port != 1 {
    Some(InvalidPort(port))
  } else if sample_rate <= 0 {
    Some(InvalidSampleRate(sample_rate))
  } else if block_frames < 1 || block_frames > 1023 {
    // One block is one DMA buffer: at most 4092 bytes of 4-byte frames.
    Some(InvalidBlockFrames(block_frames))
  } else if dma_blocks < 2 || dma_blocks > 16 {
    Some(InvalidDmaBlocks(dma_blocks))
  } else if pins.bclk == pins.ws ||
    pins.bclk == pins.dout ||
    pins.ws == pins.dout {
    Some(DuplicatePins(pins))
  } else {
    None
  }
}

///|
test "prop: a configuration is accepted exactly when in range, as given" {
  @qc.quick_check_fn(
    (input : ((Int32, Int32, Int32), (Int32, Int32, (Int32, Int32, Int32)))) => {
      let ((port, sample_rate, block_frames), (dma_blocks, _, pin_bits)) = input
      let port = around(port, 0, 1)
      let sample_rate = around(sample_rate, 0, 200_000)
      let block_frames = around(block_frames, 1, 1023)
      let dma_blocks = around(dma_blocks, 2, 16)
      // Few pins, so that collisions are common.
      let pins : @i2s.Pins = {
        bclk: (pin_bits.0 % 4 + 4) % 4,
        ws: (pin_bits.1 % 4 + 4) % 4,
        dout: (pin_bits.2 % 4 + 4) % 4,
      }
      let expected = expected_error(
        sample_rate, block_frames, pins, port, dma_blocks,
      )
      let config = @i2s.Config(
        sample_rate~,
        block_frames~,
        pins~,
        port~,
        dma_blocks~,
      ) catch {
        error => return Some(error) == expected
      }
      expected is None &&
      config.sample_rate == sample_rate &&
      config.block_frames == block_frames &&
      config.dma_blocks == dma_blocks &&
      config.port == port &&
      config.pins == pins &&
      config.block_duration_us() ==
      block_frames.to_double() * 1_000_000.0 / sample_rate.to_double() &&
      config.ring_duration_us() ==
      config.block_duration_us() * dma_blocks.to_double()
    },
    max_success=2000,
  )
}

///|
test "defaults: port 0 and a ring of 4 blocks" {
  let config = @i2s.Config(sample_rate=48000, block_frames=128, pins={
    bclk: 7,
    ws: 8,
    dout: 9,
  })
  assert_eq((config.port, config.dma_blocks), (0, 4))
}

///|
test "dma counters subtraction computes window delta" {
  let before : @i2s.DmaCounters = { blocks_sent: 100L, underflows: 2L, }
  let after : @i2s.DmaCounters = { blocks_sent: 475L, underflows: 3L, }
  assert_eq(after - before, { blocks_sent: 375L, underflows: 1L, })
}

///|
test "prop: blocks_for_seconds(1) is the whole number of blocks nearest one second" {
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
      let blocks = config.blocks_for_seconds(1)
      let error = (blocks * block_frames - sample_rate).abs()
      blocks >= 1 && (blocks == 1 || error * 2 <= block_frames)
    },
    max_success=2000,
  )
}
