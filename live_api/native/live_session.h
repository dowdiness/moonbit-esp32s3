// A voice session with the Gemini Live API over WebSocket, for one caller task.
//
// ESP-IDF's WebSocket client task and a sender task run on core 0. They meet
// the caller only in two ring buffers: no callback reaches the caller, and no
// call here allocates after moonbit_esp32s3_live_open. There is one session at a
// time; every function but `open` and `close` needs it open.
#pragma once

#include <stdint.h>

#define LIVE_REPLY_SAMPLES 480      // one block of a reply: 20 ms at 24 kHz
#define LIVE_MAX_VOICE_SAMPLES 640  // the user's voice: up to 40 ms at 16 kHz

typedef enum {
  LIVE_EVENT_NONE = 0,
  LIVE_EVENT_OPENED = 1,  // setup acknowledged: ready for the user's turn
  LIVE_EVENT_CLOSED = 2,  // with a WebSocket close code or HTTP status
  LIVE_EVENT_REPLY_VOICE = 3,
  LIVE_EVENT_REPLY_COMPLETED = 4,
} live_event_t;

// What became of something to send.
typedef enum {
  LIVE_QUEUED = 0,
  LIVE_NO_SESSION = 1,
  LIVE_NO_USER_TURN = 2,  // the turn never started, or ended with its session
  LIVE_NETWORK_BEHIND = 3,
  LIVE_TURN_ALREADY_OPEN = 4,  // a mistake of the caller
} live_delivery_t;

// Connect to `uri` (ws:// or wss://), send `setup_message` after every
// connection and reconnect whenever the connection ends. The strings are
// copied. The buffers are in PSRAM when the firmware has it. The network must be
// up. 0 or an esp_err_t.
int32_t moonbit_esp32s3_live_open(const char *uri, const char *setup_message,
                                  int32_t reply_buffer_bytes, int32_t voice_buffer_bytes);

// Close the connection and free everything. Does nothing without a session.
void moonbit_esp32s3_live_close(void);

// The rest never waits, and returns a live_delivery_t.

// Open the user's turn. That stops a reply in progress: whatever of it is queued
// or still to come is dropped. Unless this returns LIVE_QUEUED, nothing changes.
int32_t moonbit_esp32s3_live_start_user_turn(void);

// Queue some of the user's voice, up to LIVE_MAX_VOICE_SAMPLES.
int32_t moonbit_esp32s3_live_send_voice(const int16_t *samples, int32_t sample_count);

// End the user's turn: LIVE_QUEUED or LIVE_NO_USER_TURN.
int32_t moonbit_esp32s3_live_ask_for_reply(void);

// Wait up to `timeout_ms` for the next event, a live_event_t. A block of the
// reply goes to `reply` (LIVE_REPLY_SAMPLES), the code of a closed session to
// `code`. The end of a reply is filled up with silence.
int32_t moonbit_esp32s3_live_next_event(int16_t *reply, int32_t *code, int32_t timeout_ms);
