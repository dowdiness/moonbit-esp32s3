// Checks the I2S output bit for bit on the board alone: the channel's input
// reads DOUT back inside the chip, and every received frame must be the test
// signal sent, in order, after the initial silence.

///|
let configurations : Array[(Int32, Int32)] = [
  (48000, 128),
  (48000, 64),
  (44100, 128),
  (22050, 256),
  (48000, 1023),
]

///|
const SECONDS : Int32 = 3

///|
fn check(sample_rate : Int32, block_frames : Int32) -> Bool raise @i2s.I2sError {
  let config = @i2s.Config(
    sample_rate~,
    block_frames~,
    pins=@board.loopback_test,
  ) catch {
    error => abort("\{error}")
  }
  let output = config.open_loopback().start()
  let sent = config.new_block()
  let received = config.new_block()
  let checker = @loopcheck.Checker()
  let blocks = SECONDS * @playback.window_blocks(config)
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
  let result = if checker.passed() { "OK" } else { "FAILED" }
  println(
    "loopback \{sample_rate} Hz, \{block_frames} frames: \{result} latency_frames=\{checker.silent_frames()} matched=\{checker.matched()} mismatched=\{checker.mismatched()} first_mismatch=\{checker.first_mismatch()} queue_overflows=\{stats.dma_queue_overflows} loop_allocs=\{loop_allocs}",
  )
  checker.passed()
}

///|
fn main {
  let mut failed = 0
  for configuration in configurations {
    let passed = check(configuration.0, configuration.1) catch {
      error => {
        println(
          "loopback \{configuration.0} Hz, \{configuration.1} frames: \{error}",
        )
        false
      }
    }
    if !passed {
      failed += 1
    }
  }
  println(
    if failed == 0 {
      "loopback check: OK"
    } else {
      "loopback check: FAILED in \{failed} configurations"
    },
  )
}
