// Host definitions of the symbols settings.mbt binds, so the example links under
// `moon build`. Firmware links firmware/live_voice_config instead.
#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_wifi_ssid(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_wifi_password(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_uri(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_model(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT moonbit_bytes_t live_voice_instruction(void) { host_unsupported(__func__); }
