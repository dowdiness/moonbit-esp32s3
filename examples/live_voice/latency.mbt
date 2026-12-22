// How long the parts of a turn take, as this program sees them: the button is
// pressed, the first of the user's voice is queued to send, the first of the reply
// arrives, and it is in the speaker's DMA ring.

///|
/// Longer than this is a noticeable pause.
let noticeable_pause : @time.Duration = @time.seconds(1)

///|
/// The latest milestone of the current turn.
priv enum Milestone {
  /// Nothing to measure until the next press of the button.
  TurnMeasured
  ButtonPressed
  VoiceQueued
  ReplyArrived
}

///|
priv struct TurnLatency {
  press_to_queue : @perf.LatencyTracker
  /// Contains the user's speech.
  queue_to_reply : @perf.LatencyTracker
  /// The wait the user notices.
  release_to_reply : @perf.LatencyTracker
  reply_to_speaker : @perf.LatencyTracker
  mut milestone : Milestone
  mut reached_at : @time.Instant
  mut released_at : @time.Instant
}

///|
fn TurnLatency::TurnLatency() -> TurnLatency {
  let tracker = () => @perf.LatencyTracker(budget=noticeable_pause)
  let now = @esp.now()
  {
    press_to_queue: tracker(),
    queue_to_reply: tracker(),
    release_to_reply: tracker(),
    reply_to_speaker: tracker(),
    milestone: TurnMeasured,
    reached_at: now,
    released_at: now,
  }
}

///|
/// The turn has come to `milestone`; the time since the one before goes to
/// `tracker`.
fn TurnLatency::reach(
  self : TurnLatency,
  milestone : Milestone,
  tracker : @perf.LatencyTracker,
) -> Unit {
  let now = @esp.now()
  tracker.record(now.since(self.reached_at))
  self.milestone = milestone
  self.reached_at = now
}

///|
fn TurnLatency::button_pressed(self : TurnLatency) -> Unit {
  self.milestone = ButtonPressed
  self.reached_at = @esp.now()
}

///|
fn TurnLatency::button_released(self : TurnLatency) -> Unit {
  self.released_at = @esp.now()
}

///|
fn TurnLatency::voice_queued(self : TurnLatency) -> Unit {
  if self.milestone is ButtonPressed {
    self.reach(VoiceQueued, self.press_to_queue)
  }
}

///|
fn TurnLatency::reply_arrived(self : TurnLatency) -> Unit {
  if self.milestone is VoiceQueued {
    self.release_to_reply.record(@esp.now().since(self.released_at))
    self.reach(ReplyArrived, self.queue_to_reply)
  }
}

///|
fn TurnLatency::reply_given_to_speaker(self : TurnLatency) -> Unit {
  if self.milestone is ReplyArrived {
    self.reach(TurnMeasured, self.reply_to_speaker)
    println(self)
  }
}

///|
impl Show for TurnLatency with fn output(self, logger) {
  logger.write_string(
    (
      $|latency over \{self.reply_to_speaker.sample_count()} turns
      $|  press_to_queue \{self.press_to_queue}
      $|  queue_to_reply \{self.queue_to_reply}
      $|  release_to_reply \{self.release_to_reply}
      $|  reply_to_speaker \{self.reply_to_speaker}
    ),
  )
}
