// The C in native/live_protocol.c, through host_protocol.c.

///|
#borrow(message, pcm, result)
extern "c" fn live_parse(
  message : Bytes,
  len : Int32,
  piece : Int32,
  pcm : FixedArray[Byte],
  result : FixedArray[Int32],
) -> Unit = "moonbit_esp32s3_test_live_parse"

///|
#borrow(pcm, out)
extern "c" fn live_encode(
  pcm : FixedArray[Byte],
  len : Int32,
  out : FixedArray[Byte],
) -> Int32 = "moonbit_esp32s3_test_live_encode"

///|
#borrow(events, answers, interruptions)
extern "c" fn live_turns(
  events : Bytes,
  len : Int32,
  answers : FixedArray[Int32],
  interruptions : FixedArray[Int32],
) -> Unit = "moonbit_esp32s3_test_live_turns"

///|
#borrow(events)
extern "c" fn live_message_counts(
  events : Bytes,
  len : Int32,
  queued_after : Int32,
) -> Bool = "moonbit_esp32s3_test_live_message_counts"

///|
const SETUP_COMPLETE : Int32 = 1

///|
const INTERRUPTED : Int32 = 2

///|
const TURN_COMPLETE : Int32 = 4

///|
/// Flags and audio of `message` fed `piece` bytes at a time.
fn parse(message : String, piece : Int32) -> (Int32, Array[Byte]) {
  let bytes = @utf8.encode(message)
  let pcm = FixedArray::make(bytes.length(), b'\x00')
  let result = FixedArray::make(2, 0)
  live_parse(bytes, bytes.length(), piece, pcm, result)
  (result[0], Array::makei(result[1], i => pcm[i]))
}

///|
fn encode(pcm : FixedArray[Byte]) -> String {
  let out = FixedArray::make(pcm.length() * 2 + 128, b'\xFF')
  let len = live_encode(pcm, pcm.length(), out)
  @utf8.decode(Bytes::makei(len, i => out[i])) catch {
    _ => abort("not UTF-8")
  }
}

///|
/// Every piece size gives the same answer.
fn assert_parsed(
  message : String,
  flags : Int32,
  pcm : Array[Byte],
) -> Unit raise {
  for piece in 1..<=message.length() {
    @debug.assert_eq(parse(message, piece), (flags, pcm))
  }
}

///|
test "server messages" {
  assert_parsed("{\"setupComplete\": {}}", SETUP_COMPLETE, [])
  assert_parsed("{\"serverContent\":{\"interrupted\":true}}", INTERRUPTED, [])
  assert_parsed(
    "{\n \"serverContent\": {\n \"turnComplete\": true\n }, \"usageMetadata\": {\"totalTokenCount\": 7}}",
    TURN_COMPLETE,
    [],
  )
  assert_parsed(
    "{\"serverContent\":{\"interrupted\":false,\"turnComplete\":false,\"generationComplete\":true}}",
    0,
    [],
  )
}

///|
test "audio of every part, whatever surrounds it" {
  assert_parsed(
    "{\"serverContent\":{\"modelTurn\":{\"role\":\"model\",\"parts\":[{\"text\":\"} ] \\\" data\"},{\"inlineData\":{\"mimeType\":\"audio/pcm;rate=24000\",\"data\":\"AQIDBA==\"}},{\"inlineData\":{\"data\":\"BQY=\",\"mimeType\":\"audio/pcm\"}}]},\"turnComplete\":true}}",
    TURN_COMPLETE,
    [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06'],
  )
}

///|
test "escaped Base64" {
  // 0xFB 0xFF is "+/8=", which JSON writers may escape.
  assert_parsed(
    "{\"serverContent\":{\"modelTurn\":{\"parts\":[{\"inlineData\":{\"data\":\"\\u002b\\/8\\u003d\"}}]}}}",
    0,
    [b'\xFB', b'\xFF'],
  )
}

///|
test "the same names elsewhere mean nothing" {
  assert_parsed(
    "{\"other\":{\"interrupted\":true,\"setupComplete\":{},\"data\":\"AQI=\"},\"text\":\"setupComplete\",\"turnComplete\":true,\"serverContent\":{\"x\":[true,{\"turnComplete\":true}],\"outputTranscription\":{\"text\":\"interrupted\"}}}",
    0,
    [],
  )
}

///|
test "half a sample is dropped, and too deep nesting is skipped" {
  assert_parsed(
    "{\"serverContent\":{\"modelTurn\":{\"parts\":[{\"inlineData\":{\"data\":\"AQID\"}}]}}}",
    0,
    [b'\x01', b'\x02'],
  )
  let deep = "[".repeat(40) + "{\"data\":\"AQI=\"}" + "]".repeat(40)
  assert_parsed(
    "{\"serverContent\":{\"x\":\{deep},\"interrupted\":true}}",
    INTERRUPTED,
    [],
  )
}

///|
test "prop: malformed input never breaks the next message" {
  @qc.quick_check_fn(
    (bytes : Array[Byte]) => {
      // Mostly JSON punctuation. The shim parses it twice with one parser.
      let alphabet = "{}[]:,\"\\utdata=A1 "
      let message = StringBuilder()
      for byte in bytes {
        message.write_char(
          alphabet.get_char(byte.to_int() % alphabet.length()).unwrap(),
        )
      }
      parse(message.to_string(), 3) == parse(message.to_string(), 1000)
    },
    max_success=2000,
  )
}

///|
test "client audio message" {
  inspect(
    encode([b'\x01', b'\x02', b'\x03', b'\x04']),
    content=(
      #|{"realtimeInput":{"audio":{"data":"AQIDBA==","mimeType":"audio/pcm;rate=16000"}}}
    ),
  )
  // One byte short of the message and its NUL.
  let out = FixedArray::make(81, b'\x00')
  assert_eq(live_encode([b'\x01', b'\x02', b'\x03', b'\x04'], 4, out), 0)
}

///|
test "prop: audio survives encoding and parsing" {
  @qc.quick_check_fn(
    (input : (Array[Byte], UInt16)) => {
      // Up to a few thousand bytes, longer than the parser's batches.
      let repeat = input.1.to_int() % 40 + 1
      let samples = FixedArray::makei(2 * input.0.length() * repeat, i => {
        input.0[i % input.0.length()]
      })
      let message = encode(samples)
      let start = "{\"realtimeInput\":{\"audio\":{\"data\":\"".length()
      let suffix = "\",\"mimeType\":\"audio/pcm;rate=16000\"}}}".length()
      let base64 = message[start:message.length() - suffix]
      let reply = "{\"serverContent\":{\"modelTurn\":{\"parts\":[{\"inlineData\":{\"data\":\"\{base64}\"}}]}}}"
      parse(reply, input.1.to_int() % 700 + 1) ==
      (0, Array::from_fixed_array(samples))
    },
    max_success=300,
  )
}

///|
/// What can happen to the turns, in the letters of host_protocol.c.
priv enum TurnEvent {
  SessionOpens
  SessionCloses
  UserStarts
  UserEnds
  Audio
  Completion
  ServerInterrupts
  /// The caller takes the news of the latest session, or of the one before.
  HearOpened
  HearClosed
  HearEarlierOpened
  HearEarlierClosed
}

///|
fn TurnEvent::letter(self : TurnEvent) -> Byte {
  match self {
    SessionOpens => b'o'
    SessionCloses => b'x'
    UserStarts => b'u'
    UserEnds => b'e'
    Audio => b'a'
    Completion => b'c'
    ServerInterrupts => b'i'
    HearOpened => b'O'
    HearClosed => b'X'
    HearEarlierOpened => b'P'
    HearEarlierClosed => b'Y'
  }
}

///|
fn letters(events : Array[TurnEvent]) -> Bytes {
  Bytes::makei(events.length(), i => events[i].letter())
}

///|
/// Run `events` in a session just opened: for each audio and completion whether
/// it counts, and for each event whether it outdated what was queued before.
fn in_session(events : Array[TurnEvent]) -> (Array[Bool], Array[Bool]) {
  let all = [SessionOpens, ..events]
  let answers = FixedArray::make(all.length(), 0)
  let interruptions = FixedArray::make(all.length(), 0)
  live_turns(letters(all), all.length(), answers, interruptions)
  let counted = []
  for i, event in all {
    if event is (Audio | Completion) {
      counted.push(answers[i] == 1)
    }
  }
  let outdated = Array::makei(events.length(), i => {
    interruptions[i + 1] != interruptions[i]
  })
  (counted, outdated)
}

///|
/// What the last of `events` answers, without a session to begin with.
fn last_answer(events : Array[TurnEvent]) -> Bool {
  let answers = FixedArray::make(events.length(), 0)
  let interruptions = FixedArray::make(events.length(), 0)
  live_turns(letters(events), events.length(), answers, interruptions)
  answers[events.length() - 1] == 1
}

///|
test "turns: the user's turn starts and ends once, and only in a session" {
  assert_false(last_answer([UserStarts]))
  assert_false(last_answer([UserEnds]))
  assert_true(last_answer([SessionOpens, UserStarts]))
  assert_false(last_answer([SessionOpens, UserStarts, UserStarts]))
  assert_true(last_answer([SessionOpens, UserStarts, UserEnds]))
  assert_false(last_answer([SessionOpens, UserEnds]))
  assert_false(last_answer([SessionOpens, UserStarts, UserEnds, UserEnds]))
  // The end of the session ends the turn.
  assert_false(last_answer([SessionOpens, UserStarts, SessionCloses, UserEnds]))
  assert_false(last_answer([SessionOpens, SessionCloses, UserStarts]))
}

///|
test "turns: the end of the session outdates nothing the server has said" {
  let (_, outdated) = in_session([
    Audio,
    Completion,
    SessionCloses,
    SessionOpens,
    UserStarts,
  ])
  assert_eq(outdated, [false, false, false, false, true])
}

///|
test "turns: a caller that is behind hears of every session, unless it starts a turn" {
  let two_sessions : Array[TurnEvent] = [
    SessionOpens,
    HearOpened,
    SessionCloses,
    SessionOpens,
  ]
  assert_true(last_answer([..two_sessions, HearEarlierClosed]))
  assert_true(last_answer([..two_sessions, HearEarlierClosed, HearOpened]))
  // The turn is in the second session: the end of the first is no news.
  assert_true(last_answer([..two_sessions, UserStarts]))
  assert_false(last_answer([..two_sessions, UserStarts, HearEarlierClosed]))
  assert_false(last_answer([..two_sessions, UserStarts, HearOpened]))
  assert_true(
    last_answer([..two_sessions, UserStarts, SessionCloses, HearClosed]),
  )
  assert_false(last_answer([..two_sessions, HearOpened, HearEarlierOpened]))
  // An attempt that fails before there was any session.
  assert_true(last_answer([SessionCloses, HearClosed]))
}

///|
test "turns: what the user said counts until the session ends, whatever follows" {
  let counts = (events : Array[TurnEvent], queued_after) => {
    live_message_counts(letters(events), events.length(), queued_after)
  }
  assert_true(counts([SessionOpens, UserStarts, UserEnds, UserStarts], 1))
  assert_false(counts([SessionOpens, UserStarts, SessionCloses], 1))
  assert_false(
    counts([SessionOpens, UserStarts, SessionCloses, SessionOpens], 1),
  )
  assert_true(
    counts([SessionOpens, SessionCloses, SessionOpens, UserStarts], 3),
  )
}

///|
test "turns: uninterrupted replies pass entirely" {
  let (counted, outdated) = in_session([
    Audio,
    Audio,
    Completion,
    Audio,
    Audio,
    Completion,
  ])
  assert_eq(counted, Array::make(6, true))
  assert_eq(outdated, Array::make(6, false))
}

///|
test "turns: an interrupted reply is dropped until the server confirms" {
  let (counted, _) = in_session([
    Audio,
    UserStarts,
    Audio,
    UserEnds,
    // Still the old reply, and its end.
    Audio,
    ServerInterrupts,
    Completion,
    // The next reply.
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, false, false, false, true, true])
  let (_, outdated) = in_session([Audio, UserStarts, ServerInterrupts])
  assert_eq(outdated, [false, true, true])
}

///|
test "turns: an interruption that crosses the end of the reply" {
  // The server had already finished, and will confirm nothing.
  let (counted, _) = in_session([
    Audio,
    UserStarts,
    Completion,
    UserEnds,
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, false, true, true])
}

///|
test "turns: a reply that begins to arrive during the user's turn is an old one" {
  // The user interrupted before hearing any of it.
  let (counted, _) = in_session([
    UserStarts,
    Audio,
    UserEnds,
    Audio,
    ServerInterrupts,
    Completion,
    Audio,
    Completion,
  ])
  assert_eq(counted, [false, false, false, true, true])
  // The same if the server had finished it.
  let (counted, _) = in_session([
    UserStarts,
    Audio,
    Completion,
    UserEnds,
    Audio,
    Completion,
  ])
  assert_eq(counted, [false, false, true, true])
}

///|
test "turns: the server confirms while the user still talks" {
  let (counted, _) = in_session([
    Audio,
    UserStarts,
    ServerInterrupts,
    Completion,
    UserEnds,
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, false, true, true])
}

///|
test "turns: a turn after a complete reply, or without any, loses nothing" {
  let (counted, _) = in_session([
    Audio,
    Completion,
    UserStarts,
    UserEnds,
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, true, true, true])
  let (counted, _) = in_session([
    UserStarts,
    UserEnds,
    UserStarts,
    UserEnds,
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, true])
}

///|
test "turns: a new session starts afresh" {
  let (counted, _) = in_session([
    Audio,
    UserStarts,
    SessionCloses,
    SessionOpens,
    Audio,
    Completion,
  ])
  assert_eq(counted, [true, true, true])
  let (counted, _) = in_session([
    Audio,
    ServerInterrupts,
    SessionCloses,
    SessionOpens,
    Completion,
  ])
  assert_eq(counted, [true, true])
}

///|
test "prop: nothing of a reply counts during the user's turn, and the reply after a confirmed end is" {
  @qc.quick_check_fn(
    (codes : Array[Byte]) => {
      let events = codes.map(code => {
        match code.to_int() % 5 {
          0 => UserStarts
          1 => UserEnds
          2 => ServerInterrupts
          3 => Completion
          _ => Audio
        }
      })
      let known = [UserEnds, Completion, Audio, Completion]
      let (counted, _) = in_session([..events, ..known])
      let mut speaking = false
      let mut answered = 0
      let mut ok = true
      for event in events {
        match event {
          UserStarts => speaking = true
          UserEnds => speaking = false
          Audio | Completion => {
            ok = ok && !(speaking && counted[answered])
            answered += 1
          }
          _ => ()
        }
      }
      ok && counted[counted.length() - 2] && counted[counted.length() - 1]
    },
    max_success=2000,
  )
}

///|
test "closing twice does not reach the session after it" {
  let session : Session = {
    reply: @pcm.MonoBlock(frames=REPLY_BLOCK_FRAMES),
    code: FixedArray::make(1, 0),
    is_closed: true,
  }
  // Reaching C would abort: the host has only stubs.
  session.close()
}

///|
test "the setup message asks for speech and turns voice detection off" {
  inspect(
    setup_message(model="m", system_instruction="Say \"hi\"\n"),
    content=(
      #|{"setup":{"model":"models/m","generationConfig":{"responseModalities":["AUDIO"]},"realtimeInputConfig":{"automaticActivityDetection":{"disabled":true}},"systemInstruction":{"parts":[{"text":"Say \"hi\"\n"}]}}}
    ),
  )
}

///|
test "buffers are sized in time" {
  assert_eq(
    pcm_bytes(@time.seconds(20), sample_rate=REPLY_SAMPLE_RATE),
    960_000,
  )
  assert_eq(pcm_bytes(@time.seconds(2), sample_rate=VOICE_SAMPLE_RATE), 64_000)
  // 4.3 GB must not wrap around to a small buffer.
  let too_long = try
    pcm_bytes(@time.seconds(89_479), sample_rate=REPLY_SAMPLE_RATE)
  catch {
    _ => true
  } noraise {
    _ => false
  }
  assert_true(too_long)
}
