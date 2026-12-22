// A voice session with the Gemini Live API over WebSocket. The network runs in
// ESP-IDF tasks on core 0 (native/live_session.h); the program takes events and
// queues audio without waiting for it. It alone knows whose turn it is, and drops
// what is left of an interrupted reply. `@conversation` decides what to do with the
// events.

///|
/// The Live API takes the user's voice at 16 kHz…
pub const VOICE_SAMPLE_RATE : Int32 = 16_000

///|
/// …and replies at 24 kHz.
pub const REPLY_SAMPLE_RATE : Int32 = 24_000

///|
/// How much of a reply comes at a time: 20 ms.
pub const REPLY_BLOCK_FRAMES : Int32 = 480

///|
/// What became of something to send. Sending never waits.
#derive(Debug, Eq)
pub(all) enum Delivery {
  Queued
  /// Not queued: there is no session to start a turn in.
  NoSession
  /// Not queued: the user's turn never started, or ended with its session.
  NoUserTurn
  /// Not queued: the network has fallen behind.
  NetworkBehind
}

///|
pub impl Show for Delivery with fn output(self, logger) {
  logger.write_string(
    match self {
      Queued => "queued"
      NoSession => "there is no session"
      NoUserTurn => "the user's turn is over"
      NetworkBehind => "the network has fallen behind"
    },
  )
}

///|
/// The firmware's one Live API session, reopened whenever it ends.
pub struct Session {
  /// The latest block of the reply.
  priv reply : @pcm.MonoBlock
  /// The code of the latest `Closed`: one Int32 for C to write to.
  priv code : FixedArray[Int32]
  priv mut is_closed : Bool
}

///|
#borrow(uri, setup_message)
extern "c" fn ffi_open(
  uri : Bytes,
  setup_message : Bytes,
  reply_buffer_bytes : Int32,
  voice_buffer_bytes : Int32,
) -> Int32 = "moonbit_esp32s3_live_open"

///|
extern "c" fn ffi_close() -> Unit = "moonbit_esp32s3_live_close"

///|
#borrow(samples)
extern "c" fn ffi_send_voice(
  samples : FixedArray[Int16],
  sample_count : Int32,
) -> Int32 = "moonbit_esp32s3_live_send_voice"

///|
extern "c" fn ffi_ask_for_reply() -> Int32 = "moonbit_esp32s3_live_ask_for_reply"

///|
extern "c" fn ffi_start_user_turn() -> Int32 = "moonbit_esp32s3_live_start_user_turn"

///|
#borrow(reply, code)
extern "c" fn ffi_next_event(
  reply : FixedArray[Int16],
  code : FixedArray[Int32],
  timeout_ms : Int32,
) -> Int32 = "moonbit_esp32s3_live_next_event"

///|
/// Start opening a session at `uri` (`ws://` or `wss://`) and return; an
/// `Opened` event follows. The network must be up. An ephemeral token belongs in
/// the URI's `access_token` parameter. `model` is a name such as
/// `gemini-2.5-flash-native-audio-preview-12-2025`.
///
/// `reply_buffer` is how much of a reply can wait to be played. Replies arrive
/// faster than they play; when the buffer is full, the server has to wait.
/// `voice_buffer` is how long the network may stall while the user talks. Both
/// are in PSRAM if the firmware has it, in internal RAM otherwise, and at least 8192 bytes: about 0.2 s of
/// a reply and 0.3 s of the user's voice.
pub fn Session::open(
  uri~ : String,
  model~ : String,
  system_instruction? : String,
  reply_buffer~ : @time.Duration,
  voice_buffer~ : @time.Duration,
) -> Session raise @esp.EspError {
  @esp.check(
    ffi_open(
      c_string(uri),
      c_string(setup_message(model~, system_instruction?)),
      pcm_bytes(reply_buffer, sample_rate=REPLY_SAMPLE_RATE),
      pcm_bytes(voice_buffer, sample_rate=VOICE_SAMPLE_RATE),
    ),
  )
  {
    reply: @pcm.MonoBlock(frames=REPLY_BLOCK_FRAMES),
    code: FixedArray::make(1, 0),
    is_closed: false,
  }
}

///|
const ESP_ERR_INVALID_ARG : Int32 = 0x102

///|
/// The C side knows only the current session: a closed one must not reach it.
fn Session::check_open(self : Session) -> Unit {
  guard !self.is_closed else { abort("the Live API session is closed") }
}

///|
fn pcm_bytes(
  duration : @time.Duration,
  sample_rate~ : Int32,
) -> Int32 raise @esp.EspError {
  let bytes_per_sample = 2L
  let bytes = duration.cycles(hz=sample_rate) * bytes_per_sample
  guard bytes <= @int.MAX_VALUE.to_int64() else {
    raise @esp.EspError(ESP_ERR_INVALID_ARG)
  }
  bytes.to_int()
}

///|
fn c_string(text : String) -> Bytes {
  @utf8.encode("\{text}\u{0}")
}

///|
/// The message that starts a session: spoken replies, and no automatic voice
/// detection, because the button marks where the user's turn starts and ends.
fn setup_message(model~ : String, system_instruction? : String) -> String {
  let setup : Map[String, Json] = {
    "model": Json::string("models/\{model}"),
    "generationConfig": { "responseModalities": ["AUDIO"] },
    "realtimeInputConfig": {
      "automaticActivityDetection": { "disabled": true },
    },
  }
  if system_instruction is Some(text) {
    setup["systemInstruction"] = { "parts": [{ "text": Json::string(text) }] }
  }
  let message : Json = { "setup": Json::object(setup) }
  message.stringify()
}

///|
/// Wait for the next event, at most `within`. The block of a `ReplyVoice` is
/// valid until the next call; the end of a reply is filled up with silence.
///
/// Events come in order, so `Closed` follows what the server said before, however
/// long that takes to play.
pub fn Session::next_event(
  self : Session,
  within~ : @time.Duration,
) -> @conversation.SessionEvent? {
  self.check_open()
  let timeout_ms = @esp.whole_ms(within)
  // live_event_t in native/live_session.h.
  match ffi_next_event(self.reply.samples(), self.code, timeout_ms) {
    0 => None
    1 => Some(Opened)
    2 => Some(Closed(code=self.code[0]))
    3 => Some(ReplyVoice(self.reply))
    4 => Some(ReplyCompleted)
    kind => abort("live_session.c reported an unknown event: \{kind}")
  }
}

///|
/// Give the turn to the user. A reply in progress stops: what was received of it
/// and what is still to come is dropped. Unless this is `Queued`, nothing has
/// changed. The turn must not be open already.
pub fn Session::start_user_turn(self : Session) -> Delivery {
  self.check_open()
  delivery(ffi_start_user_turn())
}

///|
/// Queue up to 40 ms of the user's voice, during the user's turn.
pub fn Session::send_voice(self : Session, voice : @pcm.MonoBlock) -> Delivery {
  self.check_open()
  guard voice.frame_count() <= MAX_VOICE_FRAMES else {
    abort(
      "send_voice: \{voice.frame_count()} frames, at most \{MAX_VOICE_FRAMES}",
    )
  }
  delivery(ffi_send_voice(voice.samples(), voice.frame_count()))
}

///|
/// LIVE_MAX_VOICE_SAMPLES in native/live_session.h.
const MAX_VOICE_FRAMES : Int32 = 640

///|
/// End the user's turn, so that the model replies: `Queued` or `NoUserTurn`.
pub fn Session::ask_for_reply(self : Session) -> Delivery {
  self.check_open()
  delivery(ffi_ask_for_reply())
}

///|
fn delivery(code : Int32) -> Delivery {
  // live_delivery_t in native/live_session.h.
  match code {
    0 => Queued
    1 => NoSession
    2 => NoUserTurn
    3 => NetworkBehind
    4 => abort("start_user_turn: the user's turn is already open")
    _ => abort("live_session.c reported an unknown delivery: \{code}")
  }
}

///|
/// Close the connection for good and free its buffers. The session cannot be
/// used afterwards, except to close it again, which does nothing.
pub fn Session::close(self : Session) -> Unit {
  if !self.is_closed {
    self.is_closed = true
    ffi_close()
  }
}
