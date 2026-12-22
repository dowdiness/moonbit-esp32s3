// A push-to-talk conversation with a voice model, as a pure state machine: the
// program tells the current phase what happened, and performs the actions it
// answers with. Nothing here knows about I2S, WebSockets or ESP-IDF.
//
// The user and the model take turns: the microphone is open only while the user
// holds the button, so the model never hears its own voice from the speaker.
// Pressing the button during a reply interrupts it.

///|
#derive(Debug, Eq)
pub(all) enum Phase {
  /// There is no session. The transport opens the next one by itself.
  Offline
  /// Nobody is talking; the button starts the user's turn.
  Ready
  /// The user holds the button and talks.
  Listening
  /// The user has finished, and no reply has been heard yet.
  AwaitingReply
  /// The model's reply is playing.
  Replying
}

///|
pub impl Show for Phase with fn output(self, logger) {
  logger.write_string(
    match self {
      Offline => "offline"
      Ready => "ready"
      Listening => "listening"
      AwaitingReply => "awaiting reply"
      Replying => "replying"
    },
  )
}

///|
/// What a session with a voice model reports. The session keeps to itself what
/// the user interrupted: every `ReplyVoice` is to be heard.
#derive(Debug, Eq)
pub(all) enum SessionEvent {
  /// The model is ready for the user's voice.
  Opened
  /// The session ended, or could not be opened; why is up to the transport.
  Closed(code~ : Int32)
  ReplyVoice(@pcm.MonoBlock)
  /// The model has said everything; the last of it may still be playing.
  ReplyCompleted
}

///|
#derive(Debug, Eq)
pub(all) enum Event {
  Session(SessionEvent)
  TalkButtonPressed
  TalkButtonReleased
  UserVoiceRecorded(@pcm.MonoBlock)
  /// `StartUserTurn` or `AskForReply` was not possible.
  UserTurnFailed
  /// The speaker has played everything it was given.
  SpeakerFellSilent
  /// Reported every now and then, with the time since the phase began.
  TimePassed(in_phase~ : @time.Duration)
}

///|
#derive(Debug, Eq)
pub(all) enum Action {
  /// Give the turn to the user, which stops a reply in progress.
  StartUserTurn
  /// Record from now on, or as soon as the speaker is silent, while the phase is
  /// `Listening`.
  StartRecording
  SendUserVoice(@pcm.MonoBlock)
  /// The user's turn is over: let the model reply.
  AskForReply
  PlayReplyVoice(@pcm.MonoBlock)
  /// How loud the reply is, from 0.0 to 1.0: for a meter, or a mouth.
  ShowReplyLoudness(Float)
}

///|
/// How long to wait for a reply. The model says nothing if, for example, the
/// button was released before any speech.
pub let reply_timeout : @time.Duration = @time.seconds(10)

///|
/// The phase that follows `event`, and the actions to perform, in order. An
/// event that means nothing in this phase, such as a release of the button
/// without a press, changes nothing.
///
/// If an action fails, leave out the ones after it, and tell the phase about the
/// failure instead.
///
/// An action shares the audio block of its event: perform it before reusing the
/// block.
pub fn Phase::on(self : Phase, event : Event) -> (Phase, Array[Action]) {
  match (self, event) {
    (_, Session(Opened)) => (Ready, [])
    (_, Session(Closed(..))) => (Offline, [ShowReplyLoudness(0.0)])
    // `Ready` may be a gap in a reply, and an awaited reply may be on its way:
    // starting the turn stops them too.
    (Ready | AwaitingReply | Replying, TalkButtonPressed) =>
      (Listening, [StartUserTurn, ShowReplyLoudness(0.0), StartRecording])
    (Listening, UserVoiceRecorded(voice)) => (Listening, [SendUserVoice(voice)])
    (Listening, TalkButtonReleased) => (AwaitingReply, [AskForReply])
    // A reply that was playing goes on.
    (Listening | AwaitingReply, UserTurnFailed) =>
      (Ready, [ShowReplyLoudness(0.0)])
    // When `Ready`: the rest of a reply after a gap, or a reply after the timeout.
    (Ready | AwaitingReply | Replying, Session(ReplyVoice(voice))) =>
      (Replying, [ShowReplyLoudness(voice.rms()), PlayReplyVoice(voice)])
    // The model had nothing to say.
    (AwaitingReply, Session(ReplyCompleted)) => (Ready, [])
    (AwaitingReply, TimePassed(in_phase~)) if in_phase >= reply_timeout =>
      (Ready, [])
    (Replying, SpeakerFellSilent) => (Ready, [ShowReplyLoudness(0.0)])
    _ => (self, [])
  }
}
