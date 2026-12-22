// Push-to-talk voice conversation with the Gemini Live API: hold the button and
// talk, release it and listen, press it during a reply to interrupt.
// `@conversation` decides; this file tells it what happens and performs its
// actions.
//
// Everything here runs in the main task, on core 1. Wi-Fi, TLS and the
// WebSocket run in ESP-IDF tasks on core 0.

///|
/// How much of a reply can wait to be played, in PSRAM.
let reply_buffer : @time.Duration = @time.seconds(20)

///|
/// How long the network may stall while the user talks.
let voice_buffer : @time.Duration = @time.seconds(2)

///|
/// How often to look at the button while the microphone does not set the pace.
let button_interval : @time.Duration = @time.ms(5)

///|
/// How often to tell the conversation that time passes.
let clock_interval : @time.Duration = @time.ms(100)

///|
/// Speech is louder than this, and the pauses within it are not.
const SPEECH_LOUDNESS : Float = 0.03

///|
priv struct VoiceChat {
  talk_button : @button.Button
  microphone : Microphone
  speaker : Speaker
  /// Lit while the reply is loud: the simplest mouth.
  mouth : @board.UserLed
  session : @live_api.Session
  latency : TurnLatency
  mut phase : @conversation.Phase
  mut phase_began_at : @time.Instant
  mut clock_reported_at : @time.Instant
  /// Blocks of the user's voice the network could not take in this turn.
  mut lost_voice_blocks : Int32
}

///|
fn VoiceChat::VoiceChat(
  talk_button~ : @button.Button,
  microphone~ : Microphone,
  speaker~ : Speaker,
  mouth~ : @board.UserLed,
  session~ : @live_api.Session,
) -> VoiceChat {
  let now = @esp.now()
  {
    talk_button,
    microphone,
    speaker,
    mouth,
    session,
    latency: TurnLatency(),
    phase: Offline,
    phase_began_at: now,
    clock_reported_at: now,
    lost_voice_blocks: 0,
  }
}

///|
fn VoiceChat::run(self : VoiceChat) -> Unit raise {
  while true {
    self.check_talk_button()
    if self.phase is Listening {
      // Recording takes 20 ms, which sets the pace.
      self.record_user_voice()
      self.hear_from_session(within=@time.zero)
    } else {
      self.hear_from_session(within=button_interval)
    }
    self.check_speaker()
    self.check_clock()
  }
}

///|
fn VoiceChat::check_talk_button(self : VoiceChat) -> Unit raise {
  match self.talk_button.poll() {
    Some(Pressed) => {
      self.latency.button_pressed()
      self.tell(TalkButtonPressed)
    }
    Some(Released) => {
      self.latency.button_released()
      self.tell(TalkButtonReleased)
      self.report_lost_voice()
    }
    None => ()
  }
}

///|
fn VoiceChat::record_user_voice(self : VoiceChat) -> Unit raise {
  self.tell(UserVoiceRecorded(self.microphone.record()))
}

///|
fn VoiceChat::hear_from_session(
  self : VoiceChat,
  within~ : @time.Duration,
) -> Unit raise {
  guard self.session.next_event(within~) is Some(event) else { return }
  match event {
    Closed(code~) => println("session closed: \{code}")
    ReplyVoice(_) => self.latency.reply_arrived()
    Opened | ReplyCompleted => ()
  }
  self.tell(Session(event))
}

///|
fn VoiceChat::check_speaker(self : VoiceChat) -> Unit raise {
  if self.phase is Replying && self.speaker.is_silent() {
    self.tell(SpeakerFellSilent)
  }
}

///|
fn VoiceChat::check_clock(self : VoiceChat) -> Unit raise {
  let now = @esp.now()
  if now.since(self.clock_reported_at) >= clock_interval {
    self.clock_reported_at = now
    self.tell(TimePassed(in_phase=now.since(self.phase_began_at)))
  }
}

///|
/// Tell the conversation what happened, and do what it answers.
fn VoiceChat::tell(self : VoiceChat, event : @conversation.Event) -> Unit raise {
  let mut untold = Some(event)
  while untold is Some(event) {
    untold = None
    let (next_phase, actions) = self.phase.on(event)
    if next_phase != self.phase {
      println("\{self.phase} -> \{next_phase}")
      self.phase = next_phase
      self.phase_began_at = @esp.now()
    }
    for action in actions {
      untold = self.perform(action)
      if untold is Some(_) {
        break
      }
    }
  }
}

///|
/// The event to tell the conversation if `action` failed.
fn VoiceChat::perform(
  self : VoiceChat,
  action : @conversation.Action,
) -> @conversation.Event? raise {
  match action {
    StartUserTurn =>
      match self.session.start_user_turn() {
        Queued => ()
        failure => {
          println("your turn could not start: \{failure}")
          return Some(UserTurnFailed)
        }
      }
    // The end of an interrupted reply is still in the DMA ring: up to 80 ms.
    StartRecording => {
      self.speaker.wait_until_silent()
      self.microphone.start_from_now()
    }
    SendUserVoice(voice) =>
      match self.session.send_voice(voice) {
        Queued => self.latency.voice_queued()
        // The end of the session is reported as such.
        NoSession | NoUserTurn => ()
        NetworkBehind => self.lost_voice_blocks += 1
      }
    AskForReply =>
      match self.session.ask_for_reply() {
        Queued => ()
        failure => {
          println("no reply will come: \{failure}")
          return Some(UserTurnFailed)
        }
      }
    PlayReplyVoice(voice) => {
      self.speaker.play(voice)
      self.latency.reply_given_to_speaker()
    }
    ShowReplyLoudness(loudness) =>
      self.mouth.set_lit(loudness >= SPEECH_LOUDNESS)
  }
  None
}

///|
fn VoiceChat::report_lost_voice(self : VoiceChat) -> Unit {
  if self.lost_voice_blocks > 0 {
    println(
      "the network has fallen behind: \{self.lost_voice_blocks} blocks of your voice are lost",
    )
    self.lost_voice_blocks = 0
  }
}

///|
fn chat(settings : Settings) -> Unit raise {
  let talk_button = @button.Button(pin=@board.TALK_BUTTON_PIN)
  let mouth = @board.UserLed()
  println("live voice: joining \{settings.wifi_ssid}")
  @wifi.connect(
    ssid=settings.wifi_ssid,
    password=settings.wifi_password,
    within=@time.seconds(30),
  )
  let output = @i2s.Output::open(speaker_config())
  defer output.close()
  let input = @i2s.Input::open(microphone_config())
  defer input.close()
  let session = @live_api.Session::open(
    uri=settings.uri,
    model=settings.model,
    system_instruction=settings.instruction,
    reply_buffer~,
    voice_buffer~,
  )
  defer session.close()
  VoiceChat(
    talk_button~,
    microphone=Microphone(input),
    speaker=Speaker(output),
    mouth~,
    session~,
  ).run()
}

///|
fn main {
  chat(Settings::load()) catch {
    error => abort("live voice: \{error}")
  }
}
