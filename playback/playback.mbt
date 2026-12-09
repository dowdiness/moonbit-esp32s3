// The measured playback loop shared by the audio programs: fill a block, write
// it, and once a second print what the loop cost. It knows nothing about the
// sound; `fill` makes it.

///|
/// A named processing stage timed inside `fill` and reported once per window.
pub(all) struct Stage {
  name : String
  tracker : @perf.LatencyTracker
}

///|
/// How long `run` plays before returning.
#derive(Debug, Eq)
pub(all) enum RunLimit {
  Forever
  Windows(Int32)
}

///|
fn blocks_per_window(config : @i2s.Config) -> Int32 {
  let blocks = (config.sample_rate.to_double() / config.block_frames.to_double())
    .round()
    .to_int()
  blocks.max(1)
}

///|
fn format_window_report(
  window : Int32,
  blocks : Int32,
  format_us : Int64,
  print_us : Int64,
  work : @perf.LatencyTracker,
  write : @perf.LatencyTracker,
  stages : Array[Stage],
  dma_delta : @i2s.DmaCounters,
  dma_total : @i2s.DmaCounters,
  loop_allocs : Int64,
) -> String {
  let report = StringBuilder()
  report.write_string(
    "window \{window}: blocks=\{blocks} format_us=\{format_us} print_us=\{print_us}",
  )
  report.write_string("\n  work_us \{work}")
  for stage in stages {
    report.write_string("\n  \{stage.name}_us \{stage.tracker}")
  }
  report.write_string("\n  write_us \{write}")
  report.write_string(
    "\n  dma written=\{blocks} \{dma_delta} total_underflows=\{dma_total.underflows}",
  )
  report.write_string(
    "\n  heap \{@esp.heap_info()} \{@runtime.alloc_stats()} loop_allocs=\{loop_allocs}",
  )
  report.to_string()
}

///|
/// Play `fill`ed blocks through `output` according to `limit` (`Forever` by
/// default). Before each write `fill` refills the PCM block; `stages` are
/// timings `fill` keeps of its own steps, printed and reset with each report.
/// docs/audio.md explains the report.
pub fn run(
  output : @i2s.Output,
  fill~ : (@pcm.StereoBlock) -> Unit,
  stages~ : Array[Stage] = [],
  limit~ : RunLimit = Forever,
) -> Unit raise @i2s.I2sError {
  let config = output.config
  let block = @pcm.StereoBlock(frames=config.block_frames)
  let blocks = blocks_per_window(config)
  let budget_us = config.block_duration_us().floor().to_int64()
  let work = @perf.LatencyTracker(budget_us~)
  let write = @perf.LatencyTracker(budget_us~)
  let mut previous_dma = output.dma_counters()
  let mut write_end = @esp.uptime_us()
  let mut format_us = 0L
  let mut print_us = 0L
  for window = 0; ; window = window + 1 {
    if limit is Windows(max_windows) && window >= max_windows {
      break
    }
    let allocations_before = @runtime.allocation_count()
    for _ in 0..<blocks {
      fill(block)
      let write_start = @esp.uptime_us()
      work.record_us(write_start - write_end)
      output.write(block)
      write_end = @esp.uptime_us()
      write.record_us(write_end - write_start)
    }
    let loop_allocs = @runtime.allocation_count() - allocations_before
    let dma = output.dma_counters()
    let dma_delta = dma - previous_dma
    let format_start = @esp.uptime_us()
    let text = format_window_report(
      window, blocks, format_us, print_us, work, write, stages, dma_delta, dma, loop_allocs,
    )
    let print_start = @esp.uptime_us()
    format_us = print_start - format_start
    println(text)
    print_us = @esp.uptime_us() - print_start
    work.reset()
    write.reset()
    for stage in stages {
      stage.tracker.reset()
    }
    previous_dma = dma
  }
}
