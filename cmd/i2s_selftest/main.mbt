// Board self-test of the I2S output, with nothing connected to its pins:
// - loopback: the loopback channel reads DOUT back inside the chip, and every
//   received frame must be the test signal sent, in order.
// - states: opening a busy port raises, closing twice is harmless, and a
//   forgotten channel is released.
// - clocks: the pulse counter counts BCLK and WS on their pins.

///|
priv struct AudioFormat {
  sample_rate : Int32
  block_frames : Int32
}

///|
let pins : @i2s.OutputPins = @board.selftest_pins

///|
fn make_config(format : AudioFormat) -> @i2s.OutputConfig {
  @i2s.OutputConfig(
    sample_rate=format.sample_rate,
    block_frames=format.block_frames,
    pins~,
  ) catch {
    error => abort("\{error}")
  }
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
let loopback_duration : @time.Duration = @time.seconds(3)

///|
fn verify_loopback(format : AudioFormat) -> Bool raise {
  let config = make_config(format)
  let sent = @pcm.StereoBlock(frames=config.block_frames)
  let received = @pcm.StereoBlock(frames=config.block_frames)
  let generator = @loopcheck.PatternGenerator()
  let verifier = @loopcheck.LoopbackVerifier()
  let total_blocks = config.blocks_in(loopback_duration)
  let loopback = @i2s.Loopback::open(config)
  defer loopback.close()
  let allocs_before = @runtime.allocation_count()
  for _ in 0..<total_blocks {
    generator.fill(sent)
    loopback.write(sent)
    loopback.read(into=received)
    verifier.verify(received)
  }
  let loop_allocs = @runtime.allocation_count() - allocs_before
  let dma = loopback.dma_counters()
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
  action : () -> Unit raise @i2s.ChannelError,
  expected : (@i2s.ChannelError) -> Bool,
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
/// Open a channel and drop it without `close`.
fn forget_running_output(
  config : @i2s.OutputConfig,
) -> Unit raise @i2s.ChannelError {
  @i2s.Output::open(config) |> ignore
}

///|
fn verify_states() -> Bool raise @i2s.ChannelError {
  let config = make_config({ sample_rate: 48000, block_frames: 128, })
  let output = @i2s.Output::open(config)
  let busy_port_raises = expect_error(
    "opening a port that is already open",
    () => @i2s.Output::open(config) |> ignore,
    e => e is DriverError(operation=Open, ..),
  )
  output.close()
  // Harmless, and does not touch a channel opened since.
  output.close()
  forget_running_output(config)
  let reopened = @i2s.Output::open(config) catch {
    error => {
      println(
        "state: opening a port after its channel was forgotten: FAILED (raised \{error})",
      )
      return false
    }
  }
  println("state: opening a port after its channel was forgotten: OK")
  reopened.close()
  busy_port_raises
}

///|
let clock_measurement : @time.Duration = @time.seconds(2)

///|
/// The largest sample rate error accepted, in parts per million: 0.1%, under
/// 2 cents of pitch.
const MAX_ERROR_PPM : Double = 1000.0

///|
/// The rising edges of BCLK and WS while this sleeps, and how long it did.
fn count_clock_edges(
  during~ : @time.Duration,
) -> (Int64, Int64, @time.Duration) raise @esp.EspError {
  let bclk = @edges.RisingEdgeCounter(pin=pins.bclk)
  defer bclk.close()
  let ws = @edges.RisingEdgeCounter(pin=pins.ws)
  defer ws.close()
  bclk.reset()
  ws.reset()
  let started_at = @esp.now()
  @esp.sleep(during)
  let ws_edges = ws.count()
  let bclk_edges = bclk.count()
  (bclk_edges, ws_edges, @esp.now().since(started_at))
}

///|
fn verify_clocks(sample_rate : Int32) -> Bool raise {
  let config = make_config({ sample_rate, block_frames: 128, })
  let output = @i2s.Output::open(config)
  defer output.close()
  let (bclk_edges, ws_edges, elapsed) = count_clock_edges(
    during=clock_measurement,
  )
  let seconds = elapsed.in_seconds()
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
