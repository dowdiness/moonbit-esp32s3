///|
/// Tell `phase` about `events` one after another; the phase it ends in and
/// every action on the way.
fn after(
  phase : @conversation.Phase,
  events : Array[@conversation.Event],
) -> (@conversation.Phase, Array[@conversation.Action]) {
  let actions = []
  let mut phase = phase
  for event in events {
    let (next, answer) = phase.on(event)
    phase = next
    actions.append(answer)
  }
  (phase, actions)
}

///|
/// 20 ms from the microphone.
let speech : @pcm.MonoBlock = @pcm.MonoBlock(frames=320)

///|
/// 20 ms of a reply as loud as it gets: its RMS is exactly 1.0.
let loud_reply : @pcm.MonoBlock = {
  let block = @pcm.MonoBlock(frames=480)
  block.samples().fill(32767)
  block
}

///|
/// What starts a turn.
let talk : Array[@conversation.Action] = [
  StartUserTurn,
  ShowReplyLoudness(0.0),
  StartRecording,
]

///|
let all_phases : Array[@conversation.Phase] = [
  Offline,
  Ready,
  Listening,
  AwaitingReply,
  Replying,
]

///|
test "a whole turn: connect, talk, hear the reply, ready again" {
  let story : Array[
    (@conversation.Event, @conversation.Phase, Array[@conversation.Action]),
  ] = [
    (Session(Opened), Ready, []),
    (TalkButtonPressed, Listening, talk),
    (UserVoiceRecorded(speech), Listening, [SendUserVoice(speech)]),
    (UserVoiceRecorded(speech), Listening, [SendUserVoice(speech)]),
    (TalkButtonReleased, AwaitingReply, [AskForReply]),
    (
      Session(ReplyVoice(loud_reply)),
      Replying,
      [ShowReplyLoudness(1.0), PlayReplyVoice(loud_reply)],
    ),
    (
      Session(ReplyVoice(loud_reply)),
      Replying,
      [ShowReplyLoudness(1.0), PlayReplyVoice(loud_reply)],
    ),
    (Session(ReplyCompleted), Replying, []),
    (SpeakerFellSilent, Ready, [ShowReplyLoudness(0.0)]),
    (TalkButtonPressed, Listening, talk),
  ]
  let mut phase : @conversation.Phase = Offline
  for scene in story {
    let (event, expected_phase, expected_actions) = scene
    let answer = phase.on(event)
    @debug.assert_eq(answer, (expected_phase, expected_actions))
    phase = answer.0
  }
}

///|
test "a lost session ends any phase, and the next one starts afresh" {
  for phase in all_phases {
    @debug.assert_eq(
      phase.on(Session(Closed(code=1006))),
      (Offline, [ShowReplyLoudness(0.0)]),
    )
  }
  // The button does nothing until the session is back; releasing it then does
  // not end a turn that never started.
  let (phase, actions) = after(Offline, [
    TalkButtonPressed,
    UserVoiceRecorded(speech),
    TimePassed(in_phase=@time.seconds(60)),
    Session(Opened),
    TalkButtonReleased,
  ])
  assert_true(phase is Ready)
  @debug.assert_eq(actions, [])
}

///|
test "a turn without speech: the wait for a reply ends by itself" {
  let (phase, actions) = after(Ready, [TalkButtonPressed, TalkButtonReleased])
  assert_true(phase is AwaitingReply)
  @debug.assert_eq(actions, [..talk, AskForReply])
  let just_before = @conversation.reply_timeout - @time.us(1)
  @debug.assert_eq(
    phase.on(TimePassed(in_phase=just_before)),
    (AwaitingReply, []),
  )
  @debug.assert_eq(
    phase.on(TimePassed(in_phase=@conversation.reply_timeout)),
    (Ready, []),
  )
  // The user need not wait that long.
  @debug.assert_eq(phase.on(TalkButtonPressed), (Listening, talk))
}

///|
test "a turn that cannot start or end is over" {
  let (phase, actions) = after(Ready, [
    TalkButtonPressed,
    UserTurnFailed,
    UserVoiceRecorded(speech),
    TalkButtonReleased,
  ])
  assert_true(phase is Ready)
  @debug.assert_eq(actions, [..talk, ShowReplyLoudness(0.0)])
  @debug.assert_eq(
    @conversation.Phase::AwaitingReply.on(UserTurnFailed),
    (Ready, [ShowReplyLoudness(0.0)]),
  )
}

///|
test "a reply goes on if the user's turn cannot start" {
  let (phase, _) = after(Replying, [
    TalkButtonPressed,
    UserTurnFailed,
    Session(ReplyVoice(loud_reply)),
  ])
  assert_true(phase is Replying)
}

///|
test "releasing the button matters only while listening" {
  for phase in all_phases {
    if !(phase is Listening) {
      @debug.assert_eq(phase.on(TalkButtonReleased), (phase, []))
    }
  }
}

///|
test "the user's voice is sent only while listening" {
  for phase in all_phases {
    let expected : Array[@conversation.Action] = if phase is Listening {
      [SendUserVoice(speech)]
    } else {
      []
    }
    @debug.assert_eq(phase.on(UserVoiceRecorded(speech)), (phase, expected))
  }
}

///|
test "the button interrupts a reply" {
  let (phase, actions) = after(Replying, [
    TalkButtonPressed,
    UserVoiceRecorded(speech),
    TalkButtonReleased,
  ])
  assert_true(phase is AwaitingReply)
  @debug.assert_eq(actions, [..talk, SendUserVoice(speech), AskForReply])
}

///|
test "a gap within a reply does not lose the rest" {
  let (phase, actions) = after(Replying, [
    SpeakerFellSilent,
    Session(ReplyVoice(loud_reply)),
    Session(ReplyCompleted),
    SpeakerFellSilent,
  ])
  assert_true(phase is Ready)
  @debug.assert_eq(actions, [
    ShowReplyLoudness(0.0),
    ShowReplyLoudness(1.0),
    PlayReplyVoice(loud_reply),
    ShowReplyLoudness(0.0),
  ])
}

///|
test "a model with nothing to say" {
  @debug.assert_eq(
    @conversation.Phase::AwaitingReply.on(Session(ReplyCompleted)),
    (Ready, []),
  )
}

///|
/// Sessions are rarely lost, or no conversation would get anywhere.
fn any_event(bits : UInt32) -> @conversation.Event {
  match bits % 10U {
    0U => Session(Opened)
    1U =>
      if bits % 30U == 1U {
        Session(Closed(code=1006))
      } else {
        Session(Opened)
      }
    2U => TalkButtonPressed
    3U => TalkButtonReleased
    4U => UserVoiceRecorded(speech)
    5U => Session(ReplyVoice(loud_reply))
    6U => Session(ReplyCompleted)
    7U => UserTurnFailed
    8U => SpeakerFellSilent
    _ => TimePassed(in_phase=@time.ms((bits % 20_000U).reinterpret_as_int()))
  }
}

///|
test "prop: the user's turn is open exactly while listening, and nothing plays then" {
  @qc.quick_check_fn(
    (events : Array[UInt32]) => {
      let mut phase : @conversation.Phase = Offline
      let mut turn_open = false
      let mut ok = true
      for bits in events {
        let event = any_event(bits)
        let (next, actions) = phase.on(event)
        if event is (Session(Opened | Closed(..)) | UserTurnFailed) {
          turn_open = false
        }
        for action in actions {
          match action {
            StartUserTurn => {
              ok = ok && !turn_open
              turn_open = true
            }
            AskForReply => {
              ok = ok && turn_open
              turn_open = false
            }
            StartRecording | SendUserVoice(_) => ok = ok && turn_open
            PlayReplyVoice(_) => ok = ok && !turn_open && next is Replying
            ShowReplyLoudness(_) => ()
          }
        }
        phase = next
        ok = ok && turn_open == (phase is Listening)
      }
      ok
    },
    max_success=2000,
  )
}
