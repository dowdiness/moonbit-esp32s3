// Host definitions of the functions live_api.mbt binds, so packages importing
// it link under `moon build --target native`. The session exists only on the
// chip: calling one on the host stops the program with the function's name.
// Firmware links native/live_session.c instead.
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "native/live_session.h"

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_live_open(const char *uri, const char *setup_message,
                                                     int32_t reply_buffer_bytes,
                                                     int32_t voice_buffer_bytes) {
  (void)uri;
  (void)setup_message;
  (void)reply_buffer_bytes;
  (void)voice_buffer_bytes;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_live_close(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_live_send_voice(const int16_t *samples,
                                                           int32_t sample_count) {
  (void)samples;
  (void)sample_count;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_live_ask_for_reply(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_live_start_user_turn(void) {
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_live_next_event(int16_t *reply, int32_t *code,
                                                           int32_t timeout_ms) {
  (void)reply;
  (void)code;
  (void)timeout_ms;
  host_unsupported(__func__);
}
