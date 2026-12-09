// Board self-test of the I2S output, with nothing connected to its pins:
// - loopback: the loopback channel reads DOUT back inside the chip, and every
//   received frame must be the test signal sent, in order.
// - states: closed handles, wrong block sizes and a busy port raise the
//   documented errors, and a forgotten channel is released.
// - clocks: the pulse counter counts BCLK and WS on their pins.

///|
priv struct AudioFormat {
  sample_rate : Int32
  block_frames : Int32
}

///|
let pins : @i2s.Pins = @board.i2s_selftest_pins

///|
fn make_config(format : AudioFormat) -> @i2s.Config {
  @i2s.Config(
    sample_rate=format.sample_rate,
    block_frames=format.block_frames,
    pins~,
  ) catch {
    error => abort("\{error}")
  }
}

///|
fn blocks_for_seconds(format : AudioFormat, seconds : Int32) -> Int32 {
  let per_second = (format.sample_rate.to_double() /
    format.block_frames.to_double())
    .round()
    .to_int()
    .max(1)
  seconds * per_second
}

///|
let loopback_formats : Array[AudioFormat] = [
  { sample_rate: 48000, block_frames: 128, },
  { sample_rate: 48000, block_frames: 64, },
  { sample_rate: 44100, block_frames: 128, },
  { sample_rate: 22050, block_frames: 256, },
  { sample_rate: 48000, block_frames: 1023, },
]

///|
const LOOPBACK_SECONDS : Int32 = 3

///|
fn verify_loopback(format : AudioFormat) -> Bool raise {
  let config = make_config(format)
  let sent = @pcm.StereoBlock(frames=config.block_frames)
  let received = @pcm.StereoBlock(frames=config.block_frames)
  let generator = @loopcheck.PatternGenerator()
  let verifier = @loopcheck.LoopbackVerifier()
  let total_blocks = blocks_for_seconds(format, LOOPBACK_SECONDS)
  let (dma, loop_allocs) = @i2s.Loopback::with_loopback(config, loopback => {
    let allocs_before = @runtime.allocation_count()
    for _ in 0..<total_blocks {
      generator.fill(sent)
      loopback.write(sent)
      loopback.read(received)
      verifier.verify(received)
    }
    let loop_allocs = @runtime.allocation_count() - allocs_before
    (loopback.dma_counters(), loop_allocs)
  })
  let passed = verifier.passed() && loop_allocs == 0L
  println(
    "loopback \{format.sample_rate} Hz, \{format.block_frames} frames: \{verdict(passed)} \{verifier} \{dma} loop_allocs=\{loop_allocs}",
  )
  passed
}

///|
fn verdict(passed : Bool) -> String {
  if passed {
    "OK"
  } else {
    "FAILED"
  }
}

///|
/// Run `action` and print whether it raised what `expected` accepts.
fn expect_error(
  name : String,
  action : () -> Unit raise @i2s.I2sError,
  expected : (@i2s.I2sError) -> Bool,
) -> Bool {
  let (passed, outcome) = try action() catch {
    error => (expected(error), "raised \{error}")
  } noraise {
    _ => (false, "returned")
  }
  println("state: \{name}: \{verdict(passed)} (\{outcome})")
  passed
}

///|
/// Start a channel and drop it without `close`.
fn forget_running_output(config : @i2s.Config) -> Unit raise @i2s.I2sError {
  @i2s.Output::start(config) |> ignore
}

///|
fn verify_states() -> Bool raise @i2s.I2sError {
  let config = make_config({ sample_rate: 48000, block_frames: 128, })
  let output = @i2s.Output::start(config)
  let results = [
    expect_error(
      "write of a 64-frame block to a 128-frame channel",
      () => output.write(@pcm.StereoBlock(frames=64)),
      e => e is BlockSizeMismatch(expected=128, actual=64),
    ),
    expect_error(
      "a second start of the same port",
      () => @i2s.Output::start(config) |> ignore,
      e => e is DriverError(operation=Start, ..),
    ),
  ]
  output.close()
  results.push(
    expect_error(
      "write after close",
      () => output.write(@pcm.StereoBlock(frames=config.block_frames)),
      e => e is WrongState(Write),
    ),
  )
  results.push(
    expect_error("close after close", () => output.close(), e => {
      e is WrongState(Close)
    }),
  )
  forget_running_output(config)
  let reopened = @i2s.Output::start(config) catch {
    error => {
      println(
        "state: start after a forgotten running channel: FAILED (raised \{error})",
      )
      return false
    }
  }
  println("state: start after a forgotten running channel: OK")
  reopened.close()
  results.all(passed => passed)
}

///|
const CLOCK_MS : Int32 = 2000

///|
/// The largest sample rate error accepted, in parts per million: 0.1%, under
/// 2 cents of pitch.
const MAX_ERROR_PPM : Double = 1000.0

///|
fn verify_clocks(sample_rate : Int32) -> Bool raise {
  let config = make_config({ sample_rate, block_frames: 128, })
  let (bclk_edges, ws_edges, elapsed_us) = @i2s.Output::with_output(config, _ => {
    @edges.RisingEdgeCounter::with_pin(pin=pins.bclk, bclk => {
      @edges.RisingEdgeCounter::with_pin(pin=pins.ws, ws => {
        bclk.reset()
        ws.reset()
        let start = @esp.uptime_us()
        @esp.sleep_ms(CLOCK_MS)
        let ws_edges = ws.count()
        let bclk_edges = bclk.count()
        let elapsed_us = @esp.uptime_us() - start
        (bclk_edges, ws_edges, elapsed_us)
      })
    })
  })
  let seconds = elapsed_us.to_double() / 1_000_000.0
  let ws_hz = ws_edges.to_double() / seconds
  let bclk_hz = bclk_edges.to_double() / seconds
  // 16-bit stereo: 32 bit clocks per frame. BCLK has 32 times the edges of
  // WS, so it resolves the rate 32 times finer (about 0.3 ppm in 2 s).
  let error_ppm = (bclk_hz / (32.0 * sample_rate.to_double()) - 1.0) *
    1_000_000.0
  // The counters are read a few microseconds apart: allow two frames.
  let passed = error_ppm.abs() <= MAX_ERROR_PPM &&
    (bclk_edges - 32L * ws_edges).abs() <= 64L
  println(
    "clocks \{sample_rate} Hz: \{verdict(passed)} ws_hz=\{ws_hz.round()} bclk_hz=\{bclk_hz.round()} error_ppm=\{(error_ppm * 10.0).round() / 10.0} bclk_per_ws=\{bclk_edges.to_double() / ws_edges.to_double()}",
  )
  passed
}

///|
fn main {
  let mut failed = 0
  let run = (name : String, body : () -> Bool raise) => {
    let passed = body() catch {
      error => {
        println("\{name}: FAILED (raised \{error})")
        false
      }
    }
    if !passed {
      failed += 1
    }
  }
  for format in loopback_formats {
    run("loopback \{format.sample_rate} Hz, \{format.block_frames} frames", () => {
      verify_loopback(format)
    })
  }
  run("states", () => verify_states())
  for sample_rate in [48000, 44100, 22050] {
    run("clocks \{sample_rate} Hz", () => verify_clocks(sample_rate))
  }
  println(
    if failed == 0 {
      "i2s self-test: OK"
    } else {
      "i2s self-test: FAILED (\{failed})"
    },
  )
}
