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
/// The error a configuration of these values must raise, or `None`.
fn expected_error(
  sample_rate~ : Int32,
  block_frames~ : Int32,
  pins~ : (Int32, Int32, Int32),
  port~ : Int32,
  dma_blocks~ : Int32,
) -> @i2s.ConfigError? {
  let (bclk, ws, data) = pins
  if port != 0 && port != 1 {
    Some(InvalidPort(port))
  } else if sample_rate <= 0 {
    Some(InvalidSampleRate(sample_rate))
  } else if block_frames < 1 || block_frames > 1023 {
    // One block is one DMA buffer: at most 4092 bytes of 4-byte frames.
    Some(InvalidBlockFrames(block_frames))
  } else if dma_blocks < 2 || dma_blocks > 16 {
    Some(InvalidDmaBlocks(dma_blocks))
  } else if bclk == ws || bclk == data {
    Some(PinUsedTwice(bclk))
  } else if ws == data {
    Some(PinUsedTwice(ws))
  } else {
    None
  }
}

///|
/// The error `configure` raises, or `None`.
fn raised(configure : () -> Unit raise @i2s.ConfigError) -> @i2s.ConfigError? {
  try configure() catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
test "prop: outputs and inputs accept exactly the configurations in range" {
  @qc.quick_check_fn(
    (input : ((Int32, Int32, Int32), (Int32, (Int32, Int32, Int32)))) => {
      let ((port, sample_rate, block_frames), (dma_blocks, pin_bits)) = input
      let port = around(port, 0, 1)
      let sample_rate = around(sample_rate, 0, 200_000)
      let block_frames = around(block_frames, 1, 1023)
      let dma_blocks = around(dma_blocks, 2, 16)
      // Few pins, so that collisions are common.
      let any_pin = bits => (bits % 4 + 4) % 4
      let bclk = any_pin(pin_bits.0)
      let ws = any_pin(pin_bits.1)
      let data = any_pin(pin_bits.2)
      let expected = expected_error(
        sample_rate~,
        block_frames~,
        pins=(bclk, ws, data),
        port~,
        dma_blocks~,
      )
      let output_error = raised(() => {
        @i2s.OutputConfig(
          sample_rate~,
          block_frames~,
          pins={ bclk, ws, dout: data, },
          port~,
          dma_blocks~,
        )
        |> ignore
      })
      let input_error = raised(() => {
        @i2s.InputConfig(
          sample_rate~,
          block_frames~,
          pins={ bclk, ws, din: data, },
          port~,
          dma_blocks~,
        )
        |> ignore
      })
      output_error == expected && input_error == expected
    },
    max_success=2000,
  )
}

///|
let speaker_pins : @i2s.OutputPins = { bclk: 7, ws: 8, dout: 9, }

///|
test "an output defaults to port 0 and a ring of 4 blocks" {
  let config = @i2s.OutputConfig(
    sample_rate=48000,
    block_frames=128,
    pins=speaker_pins,
  )
  assert_eq((config.port, config.dma_blocks), (0, 4))
  assert_eq(config.pins, speaker_pins)
  inspect(
    config,
    content="sample_rate=48000 block_frames=128 block=2667us dma_blocks=4 ring=10667us",
  )
}

///|
test "an input defaults to 16 kHz speech on port 1" {
  let config = @i2s.InputConfig(pins={ bclk: 1, ws: 2, din: 3, })
  assert_eq(config.port, 1)
  inspect(config, content="sample_rate=16000 block_frames=320 dma_blocks=4")
}

///|
test "dma counters subtraction computes window delta" {
  let before : @i2s.DmaCounters = { blocks_sent: 100L, underflows: 2L, }
  let after : @i2s.DmaCounters = { blocks_sent: 475L, underflows: 3L, }
  assert_eq(after - before, { blocks_sent: 375L, underflows: 1L, })
}

///|
test "prop: blocks_in is the whole number of blocks nearest the duration" {
  @qc.quick_check_fn(
    (input : (UInt32, UInt16)) => {
      let sample_rate = (input.0 % 200_000U).reinterpret_as_int() + 1
      let block_frames = input.1.to_int() % 1023 + 1
      let config = @i2s.OutputConfig(
        sample_rate~,
        block_frames~,
        pins=speaker_pins,
      ) catch {
        _ => return false
      }
      let blocks = config.blocks_in(@time.seconds(1))
      let error = (blocks * block_frames - sample_rate).abs()
      blocks >= 1 && (blocks == 1 || error * 2 <= block_frames)
    },
    max_success=2000,
  )
}
