#include "live_protocol.h"

#include <string.h>

// --- Server messages --------------------------------------------------------

// The places of a server message that matter:
//   {"setupComplete": {}}
//   {"serverContent": {"modelTurn": {"parts": [{"inlineData": {"data": "..."}}]},
//                      "interrupted": true, "turnComplete": true}}
typedef enum {
  OTHER,
  ROOT,
  SERVER_CONTENT,
  MODEL_TURN,
  PARTS,
  PART,
  INLINE_DATA,
  AUDIO,
  INTERRUPTED,
  TURN_COMPLETE,
} node_t;

static node_t member(live_parser_t *p, node_t object, const char *key) {
  switch (object) {
    case ROOT:
      if (strcmp(key, "setupComplete") == 0) {
        p->flags |= LIVE_SETUP_COMPLETE;
      }
      return strcmp(key, "serverContent") == 0 ? SERVER_CONTENT : OTHER;
    case SERVER_CONTENT:
      return strcmp(key, "modelTurn") == 0      ? MODEL_TURN
             : strcmp(key, "interrupted") == 0  ? INTERRUPTED
             : strcmp(key, "turnComplete") == 0 ? TURN_COMPLETE
                                                : OTHER;
    case MODEL_TURN:
      return strcmp(key, "parts") == 0 ? PARTS : OTHER;
    case PART:
      return strcmp(key, "inlineData") == 0 ? INLINE_DATA : OTHER;
    case INLINE_DATA:
      return strcmp(key, "data") == 0 ? AUDIO : OTHER;
    default:
      return OTHER;
  }
}

static bool readable(const live_parser_t *p) { return p->depth > 0 && p->depth <= LIVE_MAX_DEPTH; }

static bool in_object(const live_parser_t *p) {
  return readable(p) && p->objects[p->depth - 1];
}

static void open_container(live_parser_t *p, bool object) {
  if (p->depth < LIVE_MAX_DEPTH) {
    p->nodes[p->depth] = p->next;
    p->objects[p->depth] = object;
  }
  p->depth++;
  // An array of parts holds one part per element; an object names its own.
  p->next = !object && p->next == PARTS ? PART : OTHER;
  p->expect_key = object;
}

static void flush_pcm(live_parser_t *p, bool last) {
  size_t len = last ? p->pcm_len & ~(size_t)1 : p->pcm_len;
  if (len > 0) {
    p->sink(p->ctx, p->pcm, len);
  }
  p->pcm_len = 0;
}

static int base64_value(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+' || c == '-') return 62;
  if (c == '/' || c == '_') return 63;
  return -1;
}

static void audio_char(live_parser_t *p, char c) {
  int value = base64_value(c);
  if (value < 0 || p->audio_done) {
    p->audio_done = true;  // padding, or not Base64
    return;
  }
  p->bits = (p->bits << 6) | (uint32_t)value;
  p->bit_count += 6;
  if (p->bit_count >= 8) {
    p->bit_count -= 8;
    p->pcm[p->pcm_len++] = (uint8_t)(p->bits >> p->bit_count);
    if (p->pcm_len == sizeof(p->pcm)) {
      flush_pcm(p, false);
    }
  }
}

static void string_char(live_parser_t *p, char c) {
  if (p->is_key) {
    // A key too long for the buffer matches nothing.
    if (p->key_len < LIVE_KEY_BYTES) {
      p->key[p->key_len++] = c;
    }
  } else if (p->next == AUDIO) {
    audio_char(p, c);
  }
}

static void open_string(live_parser_t *p) {
  p->in_string = true;
  p->is_key = p->expect_key && in_object(p);
  p->key_len = 0;
  p->bits = 0;
  p->bit_count = 0;
  p->audio_done = false;
}

static void close_string(live_parser_t *p) {
  p->in_string = false;
  if (p->is_key) {
    p->next = OTHER;
    if (p->key_len < LIVE_KEY_BYTES) {
      p->key[p->key_len] = '\0';
      p->next = member(p, p->nodes[p->depth - 1], p->key);
    }
  } else if (p->next == AUDIO) {
    flush_pcm(p, true);
  }
}

static int hex_value(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return 0;
}

static void in_string_char(live_parser_t *p, char c) {
  if (p->unicode_left > 0) {
    p->unicode = (uint16_t)(p->unicode << 4 | hex_value(c));
    if (--p->unicode_left == 0) {
      // Keys and Base64 are ASCII; anything else matches neither.
      string_char(p, p->unicode < 0x80 ? (char)p->unicode : '?');
    }
  } else if (p->escaped) {
    p->escaped = false;
    if (c == 'u') {
      p->unicode_left = 4;
      p->unicode = 0;
    } else {
      // \" \\ \/ stand for themselves; \n and the like occur in neither.
      string_char(p, c == '"' || c == '\\' || c == '/' ? c : '?');
    }
  } else if (c == '\\') {
    p->escaped = true;
  } else if (c == '"') {
    close_string(p);
  } else {
    string_char(p, c);
  }
}

void live_parser_init(live_parser_t *p, live_audio_sink_t sink, void *ctx) {
  memset(p, 0, sizeof(*p));
  p->sink = sink;
  p->ctx = ctx;
  live_parser_begin(p);
}

void live_parser_begin(live_parser_t *p) {
  p->flags = 0;
  p->depth = 0;
  p->next = ROOT;
  p->expect_key = false;
  p->in_string = false;
  p->escaped = false;
  p->unicode_left = 0;
  p->pcm_len = 0;
}

void live_parser_feed(live_parser_t *p, const char *data, size_t len) {
  for (size_t i = 0; i < len; i++) {
    char c = data[i];
    if (p->in_string) {
      in_string_char(p, c);
      continue;
    }
    switch (c) {
      case '"':
        open_string(p);
        break;
      case '{':
        open_container(p, true);
        break;
      case '[':
        open_container(p, false);
        break;
      case '}':
      case ']':
        if (p->depth > 0) {
          p->depth--;
        }
        p->next = OTHER;
        p->expect_key = false;
        break;
      case ':':
        p->expect_key = false;
        break;
      case ',':
        p->expect_key = in_object(p);
        p->next = readable(p) && !in_object(p) && p->nodes[p->depth - 1] == PARTS ? PART : OTHER;
        break;
      case 't':  // only `true` has a t outside strings
        if (p->next == INTERRUPTED) {
          p->flags |= LIVE_INTERRUPTED;
        } else if (p->next == TURN_COMPLETE) {
          p->flags |= LIVE_TURN_COMPLETE;
        }
        break;
      default:
        break;
    }
  }
}

uint32_t live_parser_end(live_parser_t *p) {
  uint32_t flags = p->flags;
  live_parser_begin(p);
  return flags;
}

// --- Client messages --------------------------------------------------------

size_t live_encode_audio(char *out, size_t cap, const uint8_t *pcm, size_t pcm_len) {
  static const char alphabet[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  if (cap < LIVE_AUDIO_MESSAGE_BYTES(pcm_len)) {
    return 0;
  }
  size_t n = sizeof(LIVE_AUDIO_PREFIX) - 1;
  memcpy(out, LIVE_AUDIO_PREFIX, n);
  for (size_t i = 0; i < pcm_len; i += 3) {
    size_t left = pcm_len - i;
    uint32_t bits = (uint32_t)pcm[i] << 16 | (left > 1 ? (uint32_t)pcm[i + 1] << 8 : 0) |
                    (left > 2 ? pcm[i + 2] : 0);
    out[n++] = alphabet[bits >> 18];
    out[n++] = alphabet[(bits >> 12) & 63];
    out[n++] = left > 1 ? alphabet[(bits >> 6) & 63] : '=';
    out[n++] = left > 2 ? alphabet[bits & 63] : '=';
  }
  memcpy(out + n, LIVE_AUDIO_SUFFIX, sizeof(LIVE_AUDIO_SUFFIX));
  return n + sizeof(LIVE_AUDIO_SUFFIX) - 1;
}

// --- Whose turn it is ---------------------------------------------------------

void live_turns_session_opened(live_turns_t *t) {
  t->session++;
  t->in_session = true;
}

void live_turns_session_closed(live_turns_t *t) {
  t->in_session = false;
  t->user_speaking = false;
  t->reply = LIVE_REPLY_NONE;
}

bool live_turns_hear_opened(live_turns_t *t, uint32_t session) {
  if (session <= t->caller_session) {
    return false;
  }
  t->caller_session = session;
  return true;
}

bool live_turns_hear_closed(const live_turns_t *t, uint32_t session) {
  return session >= t->caller_session;
}

bool live_turns_user_starts(live_turns_t *t) {
  if (!t->in_session || t->user_speaking) {
    return false;
  }
  t->caller_session = t->session;
  t->interruptions++;
  t->user_speaking = true;
  if (t->reply == LIVE_REPLY_WANTED) {
    t->reply = LIVE_REPLY_UNWANTED;
  }
  return true;
}

bool live_turns_user_ends(live_turns_t *t) {
  bool was_speaking = t->user_speaking;
  t->user_speaking = false;
  return was_speaking;
}

bool live_turns_reply_audio(live_turns_t *t) {
  if (t->reply != LIVE_REPLY_UNWANTED) {
    t->reply = t->user_speaking ? LIVE_REPLY_UNWANTED : LIVE_REPLY_WANTED;
  }
  return t->reply == LIVE_REPLY_WANTED;
}

bool live_turns_reply_completed(live_turns_t *t) {
  bool counts =
      !t->user_speaking && (t->reply == LIVE_REPLY_NONE || t->reply == LIVE_REPLY_WANTED);
  t->reply = LIVE_REPLY_NONE;
  return counts;
}

void live_turns_reply_interrupted(live_turns_t *t) {
  t->interruptions++;
  t->reply = LIVE_REPLY_INTERRUPTED;
}

bool live_turns_reply_counts(const live_turns_t *t, uint32_t interruptions) {
  return interruptions == t->interruptions;
}

bool live_turns_message_counts(const live_turns_t *t, uint32_t session) {
  return t->in_session && session == t->session;
}
