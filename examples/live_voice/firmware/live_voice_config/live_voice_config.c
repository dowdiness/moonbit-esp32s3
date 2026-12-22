// The settings of examples/live_voice as MoonBit Bytes (UTF-8). They come from
// the build directory's sdkconfig, which git ignores.
#include <moonbit.h>
#include <string.h>

#include "sdkconfig.h"

static moonbit_bytes_t bytes_of(const char *text) {
  size_t len = strlen(text);
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)len, 0);
  memcpy(bytes, text, len);
  return bytes;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_wifi_ssid(void) {
  return bytes_of(CONFIG_LIVE_VOICE_WIFI_SSID);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_wifi_password(void) {
  return bytes_of(CONFIG_LIVE_VOICE_WIFI_PASSWORD);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_uri(void) { return bytes_of(CONFIG_LIVE_VOICE_URI); }

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_model(void) {
  return bytes_of(CONFIG_LIVE_VOICE_MODEL);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_instruction(void) {
  return bytes_of(CONFIG_LIVE_VOICE_INSTRUCTION);
}
