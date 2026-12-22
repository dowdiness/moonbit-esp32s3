// Measured audio streaming, shared by the board's audio programs and
// benchmarks: fills each block step by step, writes it to I2S, and reports once
// a second how long everything took. docs/audio.md explains the report.

///|
/// One step of filling a block, timed under its name.
pub struct Step {
  name : String
  priv run : (@pcm.StereoBlock) -> Unit
}

///|
/// `run` does its part of the work on the block being filled. A step that only
/// prepares data for the next one can ignore the block.
pub fn Step::Step(name : String, run : (@pcm.StereoBlock) -> Unit) -> Step {
  { name, run, }
}

///|
/// A step with the time it took in this window.
priv struct TimedStep {
  step : Step
  latency : @perf.LatencyTracker
}

///|
fn TimedStep::run(self : TimedStep, block : @pcm.StereoBlock) -> Unit {
  let run = self.step.run
  let started_at = @esp.now()
  run(block)
  self.latency.record(@esp.now().since(started_at))
}

///|
/// Everything measured over one window, about a second of audio.
priv struct WindowReport {
  window : Int32
  blocks : Int32
  /// What building and printing the previous report cost.
  previous_format : @time.Duration
  previous_print : @time.Duration
  /// From the end of one write to the start of the next.
  work : @perf.LatencyTracker
  steps : Array[TimedStep]
  write : @perf.LatencyTracker
  dma_in_window : @i2s.DmaCounters
  dma_since_start : @i2s.DmaCounters
  loop_allocations : Int64
}

///|
impl Show for WindowReport with fn output(self, logger) {
  logger.write_string(
    "window \{self.window}: blocks=\{self.blocks} format=\{self.previous_format} print=\{self.previous_print}",
  )
  logger.write_string("\n  work \{self.work}")
  for step in self.steps {
    logger.write_string("\n  \{step.step.name} \{step.latency}")
  }
  logger.write_string("\n  write \{self.write}")
  logger.write_string(
    "\n  dma written=\{self.blocks} \{self.dma_in_window} total_underflows=\{self.dma_since_start.underflows}",
  )
  logger.write_string(
    "\n  heap \{@esp.heap_info()} \{@runtime.allocation_stats()} loop_allocs=\{self.loop_allocations}",
  )
}

///|
/// Stream blocks through `output`, running `steps` in order to fill each one,
/// and print a report once a second. Returns after `windows` reports, or never
/// if there is no such limit.
pub fn stream(
  output : @i2s.Output,
  steps~ : Array[Step],
  windows? : Int32,
) -> Unit raise @i2s.ChannelError {
  let config = output.config
  let block = @pcm.StereoBlock(frames=config.block_frames)
  let blocks = config.blocks_in(@time.seconds(1))
  let budget = config.block_duration()
  let steps = steps.map(step => {
    step,
    latency: @perf.LatencyTracker(budget~),
  })
  let work = @perf.LatencyTracker(budget~)
  let write = @perf.LatencyTracker(budget~)
  let mut dma_before = output.dma_counters()
  let mut written_at = @esp.now()
  let mut previous_format = @time.zero
  let mut previous_print = @time.zero
  for window = 0; ; window = window + 1 {
    if windows is Some(limit) && window >= limit {
      break
    }
    let allocations_before = @runtime.allocation_count()
    for _ in 0..<blocks {
      for step in steps {
        step.run(block)
      }
      let filled_at = @esp.now()
      work.record(filled_at.since(written_at))
      output.write(block)
      written_at = @esp.now()
      write.record(written_at.since(filled_at))
    }
    let loop_allocations = @runtime.allocation_count() - allocations_before
    let dma_since_start = output.dma_counters()
    let report : WindowReport = {
      window,
      blocks,
      previous_format,
      previous_print,
      work,
      steps,
      write,
      dma_in_window: dma_since_start - dma_before,
      dma_since_start,
      loop_allocations,
    }
    let format_started_at = @esp.now()
    let text = "\{report}"
    let print_started_at = @esp.now()
    println(text)
    previous_format = print_started_at.since(format_started_at)
    previous_print = @esp.now().since(print_started_at)
    work.reset()
    write.reset()
    for step in steps {
      step.latency.reset()
    }
    dma_before = dma_since_start
  }
}
