// The Gemini Live API's messages, and whose turn it is, in plain
// C without ESP-IDF: the firmware and the host tests (live_api_wbtest.mbt) compile the
// same file. Nothing here allocates.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// --- Server messages --------------------------------------------------------

// What a server message said besides audio.
enum {
  LIVE_SETUP_COMPLETE = 1 << 0,
  LIVE_INTERRUPTED = 1 << 1,
  LIVE_TURN_COMPLETE = 1 << 2,
};

#define LIVE_MAX_DEPTH 16
#define LIVE_KEY_BYTES 16
#define LIVE_PCM_BATCH_BYTES 512  // even: every full batch is whole samples

typedef void (*live_audio_sink_t)(void *ctx, const uint8_t *pcm, size_t len);

// A streaming parser of one message at a time. It takes the bytes in pieces of
// any size, as they come from the socket, and decodes the Base64 audio on the
// way: a message of any length needs only this struct.
typedef struct {
  live_audio_sink_t sink;
  void *ctx;
  uint32_t flags;
  // Containers open around the current position: what each holds (node_t) and
  // whether it is an object. `depth` counts past LIVE_MAX_DEPTH, where
  // everything is ignored.
  uint8_t nodes[LIVE_MAX_DEPTH];
  bool objects[LIVE_MAX_DEPTH];
  int depth;
  uint8_t next;  // node_t of the next value
  bool expect_key;
  // The string being read.
  bool in_string;
  bool is_key;
  bool escaped;
  uint8_t unicode_left;  // hex digits left of a \uXXXX
  uint16_t unicode;
  char key[LIVE_KEY_BYTES];
  uint8_t key_len;
  // Base64 and its output.
  uint32_t bits;
  uint8_t bit_count;
  bool audio_done;  // padding seen
  uint8_t pcm[LIVE_PCM_BATCH_BYTES];
  size_t pcm_len;
} live_parser_t;

void live_parser_init(live_parser_t *p, live_audio_sink_t sink, void *ctx);
// Forget an unfinished message and expect a new one.
void live_parser_begin(live_parser_t *p);
void live_parser_feed(live_parser_t *p, const char *data, size_t len);
// The LIVE_* flags of the finished message.
uint32_t live_parser_end(live_parser_t *p);

// --- Client messages --------------------------------------------------------

// The start and end of the user's turn, with automatic voice detection off.
// A start interrupts a reply in progress.
#define LIVE_ACTIVITY_START "{\"realtimeInput\":{\"activityStart\":{}}}"
#define LIVE_ACTIVITY_END "{\"realtimeInput\":{\"activityEnd\":{}}}"

#define LIVE_AUDIO_PREFIX "{\"realtimeInput\":{\"audio\":{\"data\":\""
#define LIVE_AUDIO_SUFFIX "\",\"mimeType\":\"audio/pcm;rate=16000\"}}}"

// Bytes live_encode_audio writes for `pcm_len` bytes, final NUL included.
#define LIVE_AUDIO_MESSAGE_BYTES(pcm_len) \
  (sizeof(LIVE_AUDIO_PREFIX) - 1 + ((pcm_len) + 2) / 3 * 4 + sizeof(LIVE_AUDIO_SUFFIX))

// Write the `realtimeInput.audio` message for `pcm` and return its length, or
// 0 when it does not fit in `cap` bytes.
size_t live_encode_audio(char *out, size_t cap, const uint8_t *pcm, size_t pcm_len);

// --- Whose turn it is ---------------------------------------------------------

// The reply the server is sending.
typedef enum {
  LIVE_REPLY_NONE,
  LIVE_REPLY_WANTED,
  LIVE_REPLY_UNWANTED,     // the user interrupted it; the rest is still coming
  LIVE_REPLY_INTERRUPTED,  // the server has stopped it; its turnComplete follows
} live_reply_t;

// The one record of the session, the user's turn and which reply still counts.
//
// What is queued carries a number that tells whether it still counts: the user's
// messages that of their session, the audio of replies the number of
// interruptions so far. Seconds of audio can be waiting, because replies arrive
// faster than they play. An interruption makes all of it stale at once; the end
// of the session does not, so what the server has said is heard to the end.
//
// The caller is therefore behind: while it plays that audio, the session may
// have ended and the next one begun. If the user takes the turn then, the caller
// skips to the live session, and the news in between is outdated.
//
// The server replies only after the user's turn has ended. Whatever arrives
// during the turn therefore belongs to an earlier reply, as does everything
// after it up to that reply's end.
typedef struct {
  uint32_t session;  // number of the latest session
  bool in_session;   // it has not ended
  uint32_t caller_session;  // the session the caller has come to
  uint32_t interruptions;
  bool user_speaking;  // the user's turn is open
  live_reply_t reply;
} live_turns_t;

void live_turns_session_opened(live_turns_t *t);
void live_turns_session_closed(live_turns_t *t);

// The caller takes the news that `session` opened or closed off the queue;
// false: it is outdated.
bool live_turns_hear_opened(live_turns_t *t, uint32_t session);
bool live_turns_hear_closed(const live_turns_t *t, uint32_t session);

// The user takes the turn: what is queued of a reply and what is still to come
// of it no longer counts. False without a session, or if the turn is open.
bool live_turns_user_starts(live_turns_t *t);
// The user has finished: the next reply counts. False if no turn was open.
bool live_turns_user_ends(live_turns_t *t);

// Reply audio arrived; false: it does not count.
bool live_turns_reply_audio(live_turns_t *t);
// The server ended a turn; false: that was the end of an interrupted reply,
// which must not be taken for the end of the next one.
bool live_turns_reply_completed(live_turns_t *t);
// The server confirms that it stopped a reply.
void live_turns_reply_interrupted(live_turns_t *t);

// Whether part of a reply queued after so many `interruptions`, or a message of
// the user queued in `session`, still counts.
bool live_turns_reply_counts(const live_turns_t *t, uint32_t interruptions);
bool live_turns_message_counts(const live_turns_t *t, uint32_t session);
