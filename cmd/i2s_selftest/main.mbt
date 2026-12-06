// Board self-test of the I2S output, with nothing connected to its pins:
// - loopback: the channel's input reads DOUT back inside the chip, and every
//   received frame must be the test signal sent, in order.
// - states: stale handles, wrong block sizes and a busy port raise the
//   documented errors, and a forgotten channel is released.
// - clocks: the pulse counter counts BCLK and WS on their pins.

///|
let pins : @i2s.Pins = @board.i2s_selftest

///|
fn config(sample_rate : Int32, block_frames : Int32) -> @i2s.Config {
  @i2s.Config(sample_rate~, block_frames~, pins~) catch {
    error => abort("\{error}")
  }
}

///|
let loopback_configurations : Array[(Int32, Int32)] = [
  (48000, 128),
  (48000, 64),
  (44100, 128),
  (22050, 256),
  (48000, 1023),
]

///|
const LOOPBACK_SECONDS : Int32 = 3

///|
fn loopback(sample_rate : Int32, block_frames : Int32) -> Bool raise {
  let config = config(sample_rate, block_frames)
  let output = config.open_loopback().start()
  let sent = config.new_block()
  let received = config.new_block()
  let checker = @loopcheck.Checker()
  let blocks = LOOPBACK_SECONDS * @playback.window_blocks(config)
  let mut next = 0L
  let allocations_before = @esp.moonbit_allocations()
  for _ in 0..<blocks {
    @loopcheck.fill(sent, next)
    next += block_frames.to_int64()
    output.write(sent)
    output.read_loopback(received)
    checker.check(received)
  }
  let loop_allocs = @esp.moonbit_allocations() - allocations_before
  let stats = output.stats()
  output.stop().close()
  let passed = checker.passed() && loop_allocs == 0
  println(
    "loopback \{sample_rate} Hz, \{block_frames} frames: \{verdict(passed)} latency_frames=\{checker.silent_frames()} matched=\{checker.matched()} mismatched=\{checker.mismatched()} first_mismatch=\{checker.first_mismatch()} queue_overflows=\{stats.dma_queue_overflows} loop_allocs=\{loop_allocs}",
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
/// Open and start a channel and drop it without `stop` or `close`.
fn forget_running_channel(config : @i2s.Config) -> Unit raise @i2s.I2sError {
  config.open().start() |> ignore
}

///|
fn states() -> Bool raise @i2s.I2sError {
  let config = config(48000, 128)
  let stopped = config.open()
  let running = stopped.start()
  let results = [
    expect_error(
      "start of a started channel",
      () => stopped.start() |> ignore,
      e => e is WrongState(Start),
    ),
    expect_error("close of a running channel", () => stopped.close(), e => {
      e is WrongState(Close)
    }),
    expect_error(
      "write of a 64-frame block to a 128-frame channel",
      () => running.write(@pcm.StereoBlock(64)),
      e => e is BlockSize(expected=128, actual=64),
    ),
    expect_error(
      "read_loopback without loopback",
      () => running.read_loopback(config.new_block()),
      e => e is WrongState(Read),
    ),
    expect_error(
      "a second open of the same port",
      () => config.open() |> ignore,
      e => e is Driver(Open, _),
    ),
  ]
  let stopped_again = running.stop()
  results.push(
    expect_error("write after stop", () => running.write(config.new_block()), e => {
      e is WrongState(Write)
    }),
  )
  results.push(
    expect_error("stop after stop", () => running.stop() |> ignore, e => {
      e is WrongState(Stop)
    }),
  )
  stopped_again.close()
  results.push(
    expect_error("close after close", () => stopped_again.close(), e => {
      e is WrongState(Close)
    }),
  )
  results.push(
    expect_error("start after close", () => stopped_again.start() |> ignore, e => {
      e is WrongState(Start)
    }),
  )
  forget_running_channel(config)
  let reopened = config.open() catch {
    error => {
      println(
        "state: open after a forgotten running channel: FAILED (raised \{error})",
      )
      return false
    }
  }
  println("state: open after a forgotten running channel: OK")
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
fn clocks(sample_rate : Int32) -> Bool raise {
  let output = config(sample_rate, 128).open().start()
  let bclk = @edges.EdgeCounter(pins.bclk)
  let ws = @edges.EdgeCounter(pins.ws)
  bclk.clear()
  ws.clear()
  let start = @esp.uptime_us()
  @esp.sleep_ms(CLOCK_MS)
  let ws_edges = ws.count()
  let bclk_edges = bclk.count()
  let elapsed_us = @esp.uptime_us() - start
  bclk.close()
  ws.close()
  output.stop().close()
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
  for configuration in loopback_configurations {
    run("loopback \{configuration.0} Hz, \{configuration.1} frames", () => {
      loopback(configuration.0, configuration.1)
    })
  }
  run("states", () => states())
  for sample_rate in [48000, 44100, 22050] {
    run("clocks \{sample_rate} Hz", () => clocks(sample_rate))
  }
  println(
    if failed == 0 {
      "i2s self-test: OK"
    } else {
      "i2s self-test: FAILED (\{failed})"
    },
  )
}
