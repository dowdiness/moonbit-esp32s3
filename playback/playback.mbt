// The block loop shared by the audio programs: fill a block, write it, and
// once a second print what the loop cost. It knows nothing about the sound;
// `fill` makes it.

///|
pub fn window_blocks(config : @i2s.Config) -> Int32 {
  let blocks = (config.sample_rate().to_double() /
    config.block_frames().to_double())
    .round()
    .to_int()
  blocks.max(1)
}

///|
/// Microseconds since `since`, an earlier `@esp.uptime_us()`. Time a stage
/// inline with it rather than through a closure: a closure capturing locals
/// would allocate on every block.
pub fn elapsed_us(since : Int64) -> Int32 {
  (@esp.uptime_us() - since).to_int()
}

///|
/// Print the configuration the loop runs with.
pub fn print_config(config : @i2s.Config, label : String) -> Unit {
  let ring_us = config.block_us() * config.dma_blocks().to_double()
  println(
    "audio \{label}: sample_rate=\{config.sample_rate()} block_frames=\{config.block_frames()} block_us=\{config.block_us().round().to_int()} dma_blocks=\{config.dma_blocks()} ring_us=\{ring_us.round().to_int()} window_blocks=\{window_blocks(config)}",
  )
}

///|
fn write_timing(
  report : StringBuilder,
  name : String,
  timing : @perf.Timing,
) -> Unit {
  report.write_string(
    "\n  \{name}_us mean=\{timing.mean().round().to_int()} p99=\{timing.percentile(99)} max=\{timing.max()} over_block=\{timing.over_budget()}",
  )
}

///|
/// Play `fill`ed blocks through `output` for `windows` report windows, or
/// for ever when `windows` is `None`. Before each write `fill` refills
/// `block`; `stages` are timings `fill` keeps of its own steps, printed and
/// emptied with each report. docs/audio.md explains the report.
pub fn run(
  output : @i2s.Running,
  block : @pcm.StereoBlock,
  fill~ : (@pcm.StereoBlock) -> Unit,
  stages~ : Array[(String, @perf.Timing)] = [],
  windows~ : Int32? = None,
) -> Unit raise @i2s.I2sError {
  let config = output.config()
  let blocks = window_blocks(config)
  let budget_us = config.block_us().floor().to_int()
  let work = @perf.Timing(budget_us~)
  let mut previous = output.stats()
  let mut write_end = @esp.uptime_us()
  let mut format_us = 0
  let mut print_us = 0
  for window = 0
      windows is None || Some(window) != windows
      window = window + 1 {
    let allocations_before = @esp.moonbit_allocations()
    for _ in 0..<blocks {
      fill(block)
      let write_start = @esp.uptime_us()
      work.add((write_start - write_end).to_int())
      output.write(block)
      write_end = @esp.uptime_us()
    }
    let loop_allocs = @esp.moonbit_allocations() - allocations_before
    let stats = output.stats()
    let writes = stats.writes - previous.writes
    let mean_write = if writes == 0L {
      0L
    } else {
      (stats.write_us_total - previous.write_us_total) / writes
    }
    let format_start = @esp.uptime_us()
    let report = StringBuilder()
    report.write_string(
      "window \{window}: blocks=\{blocks} format_us=\{format_us} print_us=\{print_us}",
    )
    write_timing(report, "work", work)
    for stage in stages {
      write_timing(report, stage.0, stage.1)
      stage.1.reset()
    }
    report.write_string(
      "\n  write_us mean=\{mean_write} max=\{stats.write_us_max} timeouts=\{stats.timeouts - previous.timeouts} partial=\{stats.partial_writes - previous.partial_writes}",
    )
    report.write_string(
      "\n  dma written=\{writes} sent=\{stats.dma_buffers_sent - previous.dma_buffers_sent} queue_overflows=\{stats.dma_queue_overflows - previous.dma_queue_overflows} total_queue_overflows=\{stats.dma_queue_overflows}",
    )
    report.write_string(
      "\n  heap free=\{@esp.free_heap()} min_free=\{@esp.min_free_heap()} moonbit_live=\{@esp.moonbit_heap_live_bytes()} moonbit_peak=\{@esp.moonbit_heap_peak_bytes()} loop_allocs=\{loop_allocs} stack_unused=\{@esp.stack_unused_bytes()}",
    )
    let text = report.to_string()
    let print_start = @esp.uptime_us()
    format_us = (print_start - format_start).to_int()
    println(text)
    print_us = elapsed_us(print_start)
    work.reset()
    previous = stats
  }
}
