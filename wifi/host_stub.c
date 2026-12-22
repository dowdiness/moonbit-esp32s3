// Host definition of the symbol wifi.mbt binds; the radio exists only on the
// chip. Firmware links esp_idf.c instead.
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_wifi_connect(const uint8_t *ssid, int32_t ssid_len,
                                                        const uint8_t *password,
                                                        int32_t password_len,
                                                        int32_t timeout_ms) {
  (void)ssid;
  (void)ssid_len;
  (void)password;
  (void)password_len;
  (void)timeout_ms;
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", __func__);
  abort();
}
