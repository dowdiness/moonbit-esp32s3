#include "live_session.h"

#include <assert.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "esp_crt_bundle.h"
#include "esp_err.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_websocket_client.h"
#include "freertos/FreeRTOS.h"
#include "freertos/ringbuf.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "live_protocol.h"
#include "sdkconfig.h"

// Samples cross the network and the buffers as the little-endian bytes they are
// in memory.
_Static_assert(__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "PCM is little-endian");

// Timeouts in milliseconds are ticks. pdMS_TO_TICKS overflows after 71 minutes.
_Static_assert(configTICK_RATE_HZ == 1000, "live_session needs a 1 ms FreeRTOS tick");

#if CONFIG_LOG_TAG_LEVEL_IMPL_NONE
#error "Without log levels per tag, ESP-IDF's WebSocket client would log the access token"
#endif

static const char *TAG = "live_session";

#define NETWORK_CORE 0
#define CLIENT_PRIORITY 5
// Above the client task: they share the client's lock, which the client task
// would otherwise retake before the sender runs while a reply streams in.
#define SENDER_PRIORITY 6
#define CLIENT_STACK_BYTES 8192  // TLS handshake
#define SENDER_STACK_BYTES 6144  // TLS records
#define SOCKET_BUFFER_BYTES 4096
#define RECONNECT_MS 3000
#define NETWORK_TIMEOUT_MS 10000
#define RESEND_MS 20
#define MIN_RING_BYTES 8192
// Only the end of a turn may take the outbox's last bytes, so it always fits.
#define OUTBOX_RESERVE_BYTES 256
#define REPLY_BLOCK_BYTES (LIVE_REPLY_SAMPLES * sizeof(int16_t))

#if CONFIG_SPIRAM
#define RING_MEMORY MALLOC_CAP_SPIRAM
#else
#define RING_MEMORY MALLOC_CAP_INTERNAL
#endif

// Ring buffer items: a header, then the PCM.
typedef struct {
  // What the event belongs to: the session for OPENED and CLOSED, the number of
  // interruptions for what is part of a reply.
  uint32_t belongs_to;
  int32_t kind;  // live_event_t
  int32_t code;
} event_item_t;

typedef enum { SEND_ACTIVITY_START, SEND_VOICE, SEND_ACTIVITY_END } message_kind_t;

typedef struct {
  uint32_t session;
  int32_t kind;  // message_kind_t
} message_item_t;

typedef struct {
  RingbufHandle_t handle;
  uint8_t *storage;
  // In internal RAM: it holds a spinlock.
  StaticRingbuffer_t control;
} ring_t;

static struct {
  bool is_open;
  esp_websocket_client_handle_t client;
  char *setup_message;
  ring_t events;  // client task to caller
  ring_t outbox;  // caller to sender task
  SemaphoreHandle_t client_running;
  SemaphoreHandle_t sender_done;
  atomic_bool stopping;

  // Shared by all three tasks.
  portMUX_TYPE turns_lock;
  live_turns_t turns;

  // Client task only.
  bool socket_open;
  live_parser_t parser;
  uint8_t block[REPLY_BLOCK_BYTES];  // of the reply, being filled
  size_t block_len;
  uint32_t block_interruptions;
} s = {.turns_lock = portMUX_INITIALIZER_UNLOCKED};

// Sender task only.
static char message_text[LIVE_AUDIO_MESSAGE_BYTES(LIVE_MAX_VOICE_SAMPLES * sizeof(int16_t))];

#define WITH_TURNS(expression)          \
  do {                                  \
    portENTER_CRITICAL(&s.turns_lock);  \
    expression;                         \
    portEXIT_CRITICAL(&s.turns_lock);   \
  } while (0)

// --- Rings ------------------------------------------------------------------

static esp_err_t ring_create(ring_t *ring, int32_t bytes) {
  size_t size = (size_t)bytes & ~(size_t)3;
  ring->storage = heap_caps_malloc(size, RING_MEMORY | MALLOC_CAP_8BIT);
  if (ring->storage == NULL) {
    return ESP_ERR_NO_MEM;
  }
  ring->handle =
      xRingbufferCreateStatic(size, RINGBUF_TYPE_NOSPLIT, ring->storage, &ring->control);
  return ring->handle != NULL ? ESP_OK : ESP_ERR_NO_MEM;
}

static void ring_delete(ring_t *ring) {
  if (ring->handle != NULL) {
    vRingbufferDelete(ring->handle);
  }
  heap_caps_free(ring->storage);
  ring->handle = NULL;
  ring->storage = NULL;
}

// --- Client task: server to caller --------------------------------------------

static bool reply_counts(uint32_t interruptions) {
  bool counts;
  WITH_TURNS(counts = live_turns_reply_counts(&s.turns, interruptions));
  return counts;
}

// Waits while the ring is full. That stops reading the socket, and TCP slows
// the server down to playback speed.
static void push_event(live_event_t kind, uint32_t belongs_to, int32_t code, const uint8_t *pcm,
                       size_t len) {
  bool of_reply = kind == LIVE_EVENT_REPLY_VOICE || kind == LIVE_EVENT_REPLY_COMPLETED;
  void *slot = NULL;
  while (xRingbufferSendAcquire(s.events.handle, &slot, sizeof(event_item_t) + len,
                                pdMS_TO_TICKS(20)) != pdTRUE) {
    if (atomic_load(&s.stopping) || (of_reply && !reply_counts(belongs_to))) {
      return;
    }
  }
  event_item_t *item = slot;
  *item = (event_item_t){.belongs_to = belongs_to, .kind = kind, .code = code};
  if (len > 0) {
    memcpy(item + 1, pcm, len);
  }
  xRingbufferSendComplete(s.events.handle, slot);
}

static void push_block(void) {
  push_event(LIVE_EVENT_REPLY_VOICE, s.block_interruptions, 0, s.block, sizeof(s.block));
  s.block_len = 0;
}

// Fill up the last block of a reply with silence.
static void push_last_block(void) {
  if (s.block_len > 0) {
    memset(s.block + s.block_len, 0, sizeof(s.block) - s.block_len);
    push_block();
  }
}

static void on_reply_audio(void *ctx, const uint8_t *pcm, size_t len) {
  (void)ctx;
  bool counts;
  uint32_t interruptions;
  WITH_TURNS(counts = live_turns_reply_audio(&s.turns); interruptions = s.turns.interruptions);
  if (!counts) {
    return;
  }
  if (s.block_interruptions != interruptions) {
    s.block_interruptions = interruptions;
    s.block_len = 0;
  }
  while (len > 0) {
    size_t room = sizeof(s.block) - s.block_len;
    size_t n = len < room ? len : room;
    memcpy(s.block + s.block_len, pcm, n);
    s.block_len += n;
    pcm += n;
    len -= n;
    if (s.block_len == sizeof(s.block)) {
      push_block();
    }
  }
}

static void on_reply_completed(void) {
  bool counts;
  uint32_t interruptions;
  WITH_TURNS(counts = live_turns_reply_completed(&s.turns); interruptions = s.turns.interruptions);
  push_last_block();
  if (counts) {
    push_event(LIVE_EVENT_REPLY_COMPLETED, interruptions, 0, NULL, 0);
  }
}

static void on_session_opened(void) {
  uint32_t session;
  WITH_TURNS(live_turns_session_opened(&s.turns); session = s.turns.session);
  push_event(LIVE_EVENT_OPENED, session, 0, NULL, 0);
}

static void on_session_closed(int32_t code) {
  s.socket_open = false;
  uint32_t session;
  WITH_TURNS(live_turns_session_closed(&s.turns); session = s.turns.session);
  push_last_block();
  push_event(LIVE_EVENT_CLOSED, session, code, NULL, 0);
}

static void on_data(const esp_websocket_event_data_t *data) {
  // The Live API sends its JSON in binary messages, others in text messages.
  enum { CONTINUATION = 0, TEXT = 1, BINARY = 2 };
  if (data->op_code > BINARY) {
    return;  // ping, pong, close
  }
  if (data->op_code != CONTINUATION && data->payload_offset == 0) {
    live_parser_begin(&s.parser);
  }
  live_parser_feed(&s.parser, data->data_ptr, (size_t)data->data_len);
  if (!data->fin || data->payload_offset + data->data_len < data->payload_len) {
    return;
  }
  uint32_t flags = live_parser_end(&s.parser);
  if (flags & LIVE_SETUP_COMPLETE) {
    on_session_opened();
  }
  if (flags & LIVE_INTERRUPTED) {
    WITH_TURNS(live_turns_reply_interrupted(&s.turns));
  }
  if (flags & LIVE_TURN_COMPLETE) {
    on_reply_completed();
  }
}

static void on_websocket_event(void *arg, esp_event_base_t base, int32_t id, void *event_data) {
  (void)arg;
  (void)base;
  const esp_websocket_event_data_t *data = event_data;
  if (id == WEBSOCKET_EVENT_BEGIN) {
    xSemaphoreGive(s.client_running);
    return;
  }
  if (atomic_load(&s.stopping)) {
    return;
  }
  switch (id) {
    case WEBSOCKET_EVENT_CONNECTED:
      s.socket_open = true;
      if (esp_websocket_client_send_text(s.client, s.setup_message, (int)strlen(s.setup_message),
                                         pdMS_TO_TICKS(NETWORK_TIMEOUT_MS)) < 0) {
        ESP_LOGE(TAG, "setup message not sent");
      }
      break;
    case WEBSOCKET_EVENT_DATA:
      on_data(data);
      break;
    case WEBSOCKET_EVENT_DISCONNECTED: {
      // 1006: ended without a close frame (RFC 6455). A refused upgrade has an
      // HTTP status instead, such as 403 for an expired token.
      int status = data->error_handle.esp_ws_handshake_status_code;
      on_session_closed(!s.socket_open && status >= 300 ? status : 1006);
      break;
    }
    case WEBSOCKET_EVENT_CLOSED:
      on_session_closed(data->close_status_code);
      break;
    case WEBSOCKET_EVENT_ERROR:
      ESP_LOGE(TAG, "%.*s", data->data_len, data->data_ptr);
      break;
    default:
      break;
  }
}

// --- Sender task: caller to server --------------------------------------------

// False if nothing was sent: the client drops the connection when writing fails,
// but not when its lock was busy for too long.
static bool send_item(const message_item_t *item, size_t pcm_len) {
  const char *text = NULL;
  size_t text_len = 0;
  switch ((message_kind_t)item->kind) {
    case SEND_ACTIVITY_START:
      text = LIVE_ACTIVITY_START;
      text_len = sizeof(LIVE_ACTIVITY_START) - 1;
      break;
    case SEND_ACTIVITY_END:
      text = LIVE_ACTIVITY_END;
      text_len = sizeof(LIVE_ACTIVITY_END) - 1;
      break;
    case SEND_VOICE:
      text = message_text;
      text_len = live_encode_audio(message_text, sizeof(message_text), (const uint8_t *)(item + 1),
                                   pcm_len);
      break;
  }
  return esp_websocket_client_send_text(s.client, text, (int)text_len,
                                        pdMS_TO_TICKS(NETWORK_TIMEOUT_MS)) >= 0;
}

// Whether the item belongs to the live session. Once checked, a send cannot slip
// into the next session: that takes the client task RECONNECT_MS and its lock,
// for which this task, having the higher priority, is first in line.
static bool message_counts(const message_item_t *item) {
  bool counts;
  WITH_TURNS(counts = live_turns_message_counts(&s.turns, item->session));
  return counts && !atomic_load(&s.stopping);
}

static void sender_task(void *arg) {
  (void)arg;
  while (!atomic_load(&s.stopping)) {
    size_t size = 0;
    message_item_t *item = xRingbufferReceive(s.outbox.handle, &size, pdMS_TO_TICKS(50));
    if (item != NULL) {
      // Try until it is sent or its session has ended: a lost end of turn
      // would leave the server waiting for more.
      while (message_counts(item) && !send_item(item, size - sizeof(message_item_t))) {
        vTaskDelay(pdMS_TO_TICKS(RESEND_MS));
      }
      vRingbufferReturnItem(s.outbox.handle, item);
    }
  }
  xSemaphoreGive(s.sender_done);
  vTaskDelete(NULL);
}

// Only the caller queues messages, so what has room now keeps it.
static bool outbox_has_room(size_t pcm_len) {
  return xRingbufferGetCurFreeSize(s.outbox.handle) >=
         sizeof(message_item_t) + pcm_len + OUTBOX_RESERVE_BYTES;
}

static void push_message(message_kind_t kind, uint32_t session, const int16_t *samples,
                         size_t pcm_len) {
  void *slot = NULL;
  BaseType_t has_room =
      xRingbufferSendAcquire(s.outbox.handle, &slot, sizeof(message_item_t) + pcm_len, 0);
  assert(has_room == pdTRUE);
  message_item_t *item = slot;
  *item = (message_item_t){.session = session, .kind = kind};
  if (pcm_len > 0) {
    memcpy(item + 1, samples, pcm_len);
  }
  xRingbufferSendComplete(s.outbox.handle, slot);
}

// --- The caller's API ---------------------------------------------------------

static void release_all(void) {
  if (s.client != NULL) {
    esp_websocket_client_destroy(s.client);
    s.client = NULL;
  }
  ring_delete(&s.events);
  ring_delete(&s.outbox);
  if (s.client_running != NULL) {
    vSemaphoreDelete(s.client_running);
    s.client_running = NULL;
  }
  if (s.sender_done != NULL) {
    vSemaphoreDelete(s.sender_done);
    s.sender_done = NULL;
  }
  free(s.setup_message);
  s.setup_message = NULL;
  s.is_open = false;
}

int32_t moonbit_esp32s3_live_open(const char *uri, const char *setup_message,
                                  int32_t reply_buffer_bytes, int32_t voice_buffer_bytes) {
  if (s.is_open) {
    return ESP_ERR_INVALID_STATE;
  }
  if (reply_buffer_bytes < MIN_RING_BYTES || voice_buffer_bytes < MIN_RING_BYTES) {
    return ESP_ERR_INVALID_ARG;
  }
  // Both print the URI, and with it the access token: the client if the URI is
  // malformed, the transport if the connection breaks during the handshake. What
  // they have to say otherwise arrives as WEBSOCKET_EVENT_ERROR.
  esp_log_level_set("websocket_client", ESP_LOG_NONE);
  esp_log_level_set("transport_ws", ESP_LOG_NONE);

  atomic_store(&s.stopping, false);
  s.socket_open = false;
  s.block_len = 0;
  s.turns = (live_turns_t){0};
  live_parser_init(&s.parser, on_reply_audio, NULL);

  s.setup_message = strdup(setup_message);
  s.client_running = xSemaphoreCreateBinary();
  s.sender_done = xSemaphoreCreateBinary();
  bool allocated = s.setup_message != NULL && s.client_running != NULL && s.sender_done != NULL;
  esp_err_t err = allocated ? ESP_OK : ESP_ERR_NO_MEM;
  if (err == ESP_OK) {
    err = ring_create(&s.events, reply_buffer_bytes);
  }
  if (err == ESP_OK) {
    err = ring_create(&s.outbox, voice_buffer_bytes);
  }
  if (err == ESP_OK) {
    esp_websocket_client_config_t config = {
        .uri = uri,
        .task_core_id_set = true,
        .task_core_id = NETWORK_CORE,
        .task_prio = CLIENT_PRIORITY,
        .task_stack = CLIENT_STACK_BYTES,
        .buffer_size = SOCKET_BUFFER_BYTES,
        .network_timeout_ms = NETWORK_TIMEOUT_MS,
        .reconnect_timeout_ms = RECONNECT_MS,
        // The server closes sessions after a while; open the next one.
        .enable_close_reconnect = true,
        .crt_bundle_attach = esp_crt_bundle_attach,
    };
    s.client = esp_websocket_client_init(&config);
    err = s.client != NULL ? ESP_OK : ESP_ERR_INVALID_ARG;
  }
  if (err == ESP_OK) {
    err = esp_websocket_register_events(s.client, WEBSOCKET_EVENT_ANY, on_websocket_event, NULL);
  }
  if (err == ESP_OK) {
    err = esp_websocket_client_start(s.client);
  }
  if (err == ESP_OK) {
    // Stopping the client before its task runs would wait forever: the task
    // begins by declaring itself running.
    xSemaphoreTake(s.client_running, portMAX_DELAY);
  }
  if (err == ESP_OK && xTaskCreatePinnedToCore(sender_task, "live_sender", SENDER_STACK_BYTES, NULL,
                                               SENDER_PRIORITY, NULL, NETWORK_CORE) != pdPASS) {
    atomic_store(&s.stopping, true);
    esp_websocket_client_stop(s.client);
    err = ESP_ERR_NO_MEM;
  }
  if (err != ESP_OK) {
    release_all();
    return err;
  }
  s.is_open = true;
  return ESP_OK;
}

void moonbit_esp32s3_live_close(void) {
  if (!s.is_open) {
    return;
  }
  // Releases a callback waiting for room in the ring, and with it the client's
  // lock, which the sender may be waiting for.
  atomic_store(&s.stopping, true);
  xSemaphoreTake(s.sender_done, portMAX_DELAY);
  // Fails only if the client has already stopped by itself.
  esp_websocket_client_stop(s.client);
  release_all();
}

int32_t moonbit_esp32s3_live_start_user_turn(void) {
  bool in_session, speaking;
  WITH_TURNS(in_session = s.turns.in_session; speaking = s.turns.user_speaking);
  if (speaking) {
    return LIVE_TURN_ALREADY_OPEN;
  }
  if (in_session && !outbox_has_room(0)) {
    return LIVE_NETWORK_BEHIND;
  }
  bool started;
  uint32_t session;
  WITH_TURNS(started = live_turns_user_starts(&s.turns); session = s.turns.session);
  if (!started) {
    return LIVE_NO_SESSION;
  }
  push_message(SEND_ACTIVITY_START, session, NULL, 0);
  return LIVE_QUEUED;
}

int32_t moonbit_esp32s3_live_send_voice(const int16_t *samples, int32_t sample_count) {
  bool speaking;
  uint32_t session;
  WITH_TURNS(speaking = s.turns.user_speaking; session = s.turns.session);
  if (!speaking) {
    return LIVE_NO_USER_TURN;
  }
  size_t pcm_len = (size_t)sample_count * sizeof(int16_t);
  if (!outbox_has_room(pcm_len)) {
    return LIVE_NETWORK_BEHIND;
  }
  push_message(SEND_VOICE, session, samples, pcm_len);
  return LIVE_QUEUED;
}

int32_t moonbit_esp32s3_live_ask_for_reply(void) {
  bool ended;
  uint32_t session;
  WITH_TURNS(ended = live_turns_user_ends(&s.turns); session = s.turns.session);
  if (!ended) {
    return LIVE_NO_USER_TURN;
  }
  push_message(SEND_ACTIVITY_END, session, NULL, 0);
  return LIVE_QUEUED;
}

// Whether an event taken off the queue is news to the caller.
static bool hear(live_event_t kind, uint32_t belongs_to) {
  bool news = false;
  switch (kind) {
    case LIVE_EVENT_OPENED:
      WITH_TURNS(news = live_turns_hear_opened(&s.turns, belongs_to));
      break;
    case LIVE_EVENT_CLOSED:
      WITH_TURNS(news = live_turns_hear_closed(&s.turns, belongs_to));
      break;
    case LIVE_EVENT_REPLY_VOICE:
    case LIVE_EVENT_REPLY_COMPLETED:
      news = reply_counts(belongs_to);
      break;
    case LIVE_EVENT_NONE:
      break;
  }
  return news;
}

int32_t moonbit_esp32s3_live_next_event(int16_t *reply, int32_t *code, int32_t timeout_ms) {
  TickType_t start = xTaskGetTickCount();
  TickType_t timeout = (TickType_t)timeout_ms;
  for (;;) {
    TickType_t waited = xTaskGetTickCount() - start;
    size_t size = 0;
    event_item_t *item =
        xRingbufferReceive(s.events.handle, &size, waited < timeout ? timeout - waited : 0);
    if (item == NULL) {
      return LIVE_EVENT_NONE;
    }
    live_event_t kind = item->kind;
    bool news = hear(kind, item->belongs_to);
    if (kind == LIVE_EVENT_REPLY_VOICE) {
      memcpy(reply, item + 1, REPLY_BLOCK_BYTES);
    }
    *code = item->code;
    vRingbufferReturnItem(s.events.handle, item);
    if (news) {
      return kind;
    }
  }
}
