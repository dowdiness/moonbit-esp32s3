// Host tests of the C the firmware runs: native/live_protocol.c compiled as it
// is, and entry points live_api_wbtest.mbt calls. Not part of the firmware.
#include <moonbit.h>
#include <string.h>

#include "native/live_protocol.c"

typedef struct {
  uint8_t *out;
  size_t cap;
  size_t len;
} collected_t;

static void collect(void *ctx, const uint8_t *pcm, size_t len) {
  collected_t *c = ctx;
  if (len % 2 != 0 || c->len + len > c->cap) {
    abort();
  }
  memcpy(c->out + c->len, pcm, len);
  c->len += len;
}

// Parse `message` in pieces of `piece` bytes twice, to see that the first pass
// leaves nothing behind. result: flags and audio bytes of the second pass.
MOONBIT_FFI_EXPORT void moonbit_esp32s3_test_live_parse(const uint8_t *message, int32_t len,
                                                        int32_t piece, uint8_t *pcm,
                                                        int32_t *result) {
  collected_t c = {.out = pcm, .cap = Moonbit_array_length(pcm)};
  live_parser_t parser;
  live_parser_init(&parser, collect, &c);
  for (int pass = 0; pass < 2; pass++) {
    c.len = 0;
    live_parser_begin(&parser);
    for (int32_t i = 0; i < len; i += piece) {
      live_parser_feed(&parser, (const char *)message + i, len - i < piece ? len - i : piece);
    }
    result[0] = (int32_t)live_parser_end(&parser);
    result[1] = (int32_t)c.len;
  }
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_test_live_encode(const uint8_t *pcm, int32_t len,
                                                            uint8_t *out) {
  return (int32_t)live_encode_audio((char *)out, Moonbit_array_length(out), pcm, len);
}

static int32_t step(live_turns_t *turns, uint8_t event) {
  switch (event) {
    case 'o': live_turns_session_opened(turns); return 0;
    case 'x': live_turns_session_closed(turns); return 0;
    case 'u': return live_turns_user_starts(turns);
    case 'e': return live_turns_user_ends(turns);
    case 'a': return live_turns_reply_audio(turns);
    case 'c': return live_turns_reply_completed(turns);
    case 'i': live_turns_reply_interrupted(turns); return 0;
    case 'O': return live_turns_hear_opened(turns, turns->session);
    case 'X': return live_turns_hear_closed(turns, turns->session);
    case 'P': return live_turns_hear_opened(turns, turns->session - 1);
    case 'Y': return live_turns_hear_closed(turns, turns->session - 1);
    default: abort();
  }
}

// Run `events` (a letter each) from a fresh start. answers: what the function
// said, else 0; interruptions: their number after each event.
MOONBIT_FFI_EXPORT void moonbit_esp32s3_test_live_turns(const uint8_t *events, int32_t len,
                                                        int32_t *answers,
                                                        int32_t *interruptions) {
  live_turns_t turns = {0};
  for (int32_t i = 0; i < len; i++) {
    answers[i] = step(&turns, events[i]);
    interruptions[i] = (int32_t)turns.interruptions;
  }
}

// Whether a message queued after event `queued_after` still counts at the end.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_test_live_message_counts(const uint8_t *events,
                                                                    int32_t len,
                                                                    int32_t queued_after) {
  live_turns_t turns = {0};
  uint32_t session = 0;
  for (int32_t i = 0; i < len; i++) {
    step(&turns, events[i]);
    if (i == queued_after) {
      session = turns.session;
    }
  }
  return live_turns_message_counts(&turns, session);
}
