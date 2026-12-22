// Host definitions of the symbols i2s.mbt binds, so packages importing `i2s`
// link under `moon build --target native`. I2S exists only on the chip:
// calling one on the host stops the program with the function's name.
// Firmware links esp_idf.c instead.
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static _Noreturn void host_unsupported(const char *function) {
  fprintf(stderr, "%s: ESP-IDF only, not available on the host\n", function);
  abort();
}

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_i2s_tx_new(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_start(void *tx, int32_t port,
                                                        int32_t sample_rate,
                                                        int32_t block_frames,
                                                        int32_t dma_blocks, int32_t bclk,
                                                        int32_t ws, int32_t dout,
                                                        int32_t loopback) {
  (void)tx;
  (void)port;
  (void)sample_rate;
  (void)block_frames;
  (void)dma_blocks;
  (void)bclk;
  (void)ws;
  (void)dout;
  (void)loopback;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_write(void *tx, const int16_t *samples,
                                                        int32_t frames) {
  (void)tx;
  (void)samples;
  (void)frames;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_read_loopback(void *tx, int16_t *samples,
                                                                int32_t frames) {
  (void)tx;
  (void)samples;
  (void)frames;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_tx_close(void *tx) {
  (void)tx;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_tx_dma_counters(void *tx, int64_t *out) {
  (void)tx;
  (void)out;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_i2s_rx_new(void) { host_unsupported(__func__); }

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_rx_start(void *rx, int32_t port,
                                                        int32_t sample_rate,
                                                        int32_t block_frames,
                                                        int32_t dma_blocks, int32_t bclk,
                                                        int32_t ws, int32_t din) {
  (void)rx;
  (void)port;
  (void)sample_rate;
  (void)block_frames;
  (void)dma_blocks;
  (void)bclk;
  (void)ws;
  (void)din;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_rx_read(void *rx, int16_t *samples,
                                                       int32_t frames, int32_t timeout_ms) {
  (void)rx;
  (void)samples;
  (void)frames;
  (void)timeout_ms;
  host_unsupported(__func__);
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_rx_close(void *rx) {
  (void)rx;
  host_unsupported(__func__);
}
