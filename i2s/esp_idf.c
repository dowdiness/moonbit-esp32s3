// ESP-IDF implementation of the I2S channels i2s.mbt binds: standard-mode
// (Philips), 16-bit samples, ESP32-S3 as master, no MCLK. First the stereo TX
// channel, at the end of the file the mono RX channel of a microphone.
//
// A channel is a MoonBit external object (moonbit_make_external_object): the
// MoonBit runtime frees it, and its finalizer releases an ESP-IDF channel the
// program never closed. Writes copy the caller's samples into ESP-IDF's DMA
// buffers (i2s_channel_write), so DMA never reads MoonBit memory and a block
// can be refilled as soon as write returns.
//
// i2s.mbt starts a channel once, right after making it, and does not use it once
// closed; the functions here rely on that.
//
// The DMA interrupt calls the event callbacks below; they only count, in C.
// They never touch MoonBit objects or call into MoonBit.
//
// A loopback channel also has an RX channel on the same port, sharing BCLK and
// WS, whose data input is the DOUT pin itself (ESP-IDF connects both when
// din == dout): reads return what the TX side sent.
#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "driver/gpio.h"
#include "driver/i2s_std.h"
#include "esp_err.h"
#include "esp_log.h"

static const char *TAG = "i2s";

typedef struct {
  i2s_chan_handle_t handle;  // NULL before start and after close
  i2s_chan_handle_t rx;      // loopback input, or NULL
  uint32_t write_timeout_ms;
  // Monotonic counters incremented in the DMA interrupt.
  volatile uint32_t dma_blocks_sent;
  volatile uint32_t dma_underflows;
} tx_t;

enum {
  COUNTER_DMA_BLOCKS_SENT,
  COUNTER_DMA_UNDERFLOWS,
  COUNTER_COUNT,
};

// Always leaves the channel closed: there is nothing a caller could do about a
// driver that fails to stop, so that is only logged.
static void release_channel(i2s_chan_handle_t *handle, bool running) {
  if (*handle == NULL) {
    return;
  }
  esp_err_t err = running ? i2s_channel_disable(*handle) : ESP_OK;
  esp_err_t del_err = i2s_del_channel(*handle);
  if (err != ESP_OK || del_err != ESP_OK) {
    ESP_LOGE(TAG, "close: %s", esp_err_to_name(err != ESP_OK ? err : del_err));
  }
  *handle = NULL;
}

static void tx_release(tx_t *tx, bool running) {
  release_channel(&tx->handle, running);
  release_channel(&tx->rx, running);
}

// Runs when the MoonBit runtime frees the object.
static void tx_finalize(void *self) { tx_release(self, true); }

// A finished DMA buffer: one block left the I2S peripheral.
static bool on_sent(i2s_chan_handle_t handle, i2s_event_data_t *event, void *user_ctx) {
  (void)handle;
  (void)event;
  ((tx_t *)user_ctx)->dma_blocks_sent++;
  return false;
}

// ESP-IDF found every DMA buffer sent and none refilled: the output is now
// playing a buffer nobody wrote since it was last played (auto_clear makes
// that silence).
static bool on_send_q_ovf(i2s_chan_handle_t handle, i2s_event_data_t *event,
                          void *user_ctx) {
  (void)handle;
  (void)event;
  ((tx_t *)user_ctx)->dma_underflows++;
  return false;
}

// ESP-IDF's GPIO_IS_VALID_* macros shift 1ULL by the pin number, which wraps
// at 64; check the range first.
static bool valid_output_pin(int32_t pin) {
  return pin >= 0 && pin < GPIO_NUM_MAX && GPIO_IS_VALID_OUTPUT_GPIO(pin);
}

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_i2s_tx_new(void) {
  tx_t *tx = moonbit_make_external_object(tx_finalize, sizeof(tx_t));
  memset(tx, 0, sizeof(tx_t));
  return tx;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_start(tx_t *tx, int32_t port,
                                                        int32_t sample_rate,
                                                        int32_t block_frames,
                                                        int32_t dma_blocks, int32_t bclk,
                                                        int32_t ws, int32_t dout,
                                                        int32_t loopback) {
  if (!valid_output_pin(bclk) || !valid_output_pin(ws) || !valid_output_pin(dout)) {
    return ESP_ERR_INVALID_ARG;
  }
  // One DMA buffer holds one block, so each write fills exactly one buffer.
  // auto_clear zeroes a buffer once sent: an underflow plays silence instead
  // of repeating old audio.
  i2s_chan_config_t chan_cfg = I2S_CHANNEL_DEFAULT_CONFIG((i2s_port_t)port, I2S_ROLE_MASTER);
  chan_cfg.dma_desc_num = (uint32_t)dma_blocks;
  chan_cfg.dma_frame_num = (uint32_t)block_frames;
  chan_cfg.auto_clear_after_cb = true;
  esp_err_t err = i2s_new_channel(&chan_cfg, &tx->handle, loopback ? &tx->rx : NULL);
  if (err != ESP_OK) {
    tx->handle = NULL;
    tx->rx = NULL;
    return err;
  }

  i2s_std_config_t std_cfg = {
      .clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG((uint32_t)sample_rate),
      .slot_cfg =
          I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO),
      .gpio_cfg =
          {
              .mclk = I2S_GPIO_UNUSED,
              .bclk = (gpio_num_t)bclk,
              .ws = (gpio_num_t)ws,
              .dout = (gpio_num_t)dout,
              .din = loopback ? (gpio_num_t)dout : I2S_GPIO_UNUSED,
              .invert_flags = {.mclk_inv = false, .bclk_inv = false, .ws_inv = false},
          },
  };
  err = i2s_channel_init_std_mode(tx->handle, &std_cfg);
  if (err == ESP_OK && tx->rx != NULL) {
    err = i2s_channel_init_std_mode(tx->rx, &std_cfg);
  }
  if (err == ESP_OK) {
    i2s_event_callbacks_t callbacks = {.on_sent = on_sent, .on_send_q_ovf = on_send_q_ovf};
    err = i2s_channel_register_event_callback(tx->handle, &callbacks, tx);
  }
  if (err == ESP_OK && tx->rx != NULL) {
    err = i2s_channel_enable(tx->rx);
  }
  if (err == ESP_OK) {
    err = i2s_channel_enable(tx->handle);
    if (err != ESP_OK && tx->rx != NULL) {
      i2s_channel_disable(tx->rx);
    }
  }
  if (err != ESP_OK) {
    tx_release(tx, false);
    return err;
  }
  // A write waits for at most one block normally; give it the whole DMA
  // ring twice before calling the output stalled.
  uint32_t ring_ms = (uint32_t)((int64_t)dma_blocks * block_frames * 1000 / sample_rate);
  tx->write_timeout_ms = 2 * ring_ms + 20;
  return ESP_OK;
}

// Frames written (all of them unless the write timed out), or the negated
// esp_err_t.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_write(tx_t *tx, const int16_t *samples,
                                                        int32_t frames) {
  size_t bytes = (size_t)frames * 2 * sizeof(int16_t);
  size_t written = 0;
  esp_err_t err = i2s_channel_write(tx->handle, samples, bytes, &written, tx->write_timeout_ms);
  int32_t frames_written = (int32_t)(written / (2 * sizeof(int16_t)));
  if (err == ESP_ERR_TIMEOUT) {
    return frames_written;
  }
  return err == ESP_OK ? frames_written : -err;
}

// Fills `samples` from the loopback input. Frames read (all of them unless they
// did not arrive in time), or the negated esp_err_t.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_read_loopback(tx_t *tx, int16_t *samples,
                                                                int32_t frames) {
  size_t bytes_read = 0;
  esp_err_t err = i2s_channel_read(tx->rx, samples, (size_t)frames * 2 * sizeof(int16_t),
                                   &bytes_read, tx->write_timeout_ms);
  return err == ESP_OK || err == ESP_ERR_TIMEOUT ? (int32_t)(bytes_read / (2 * sizeof(int16_t)))
                                                 : -err;
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_tx_close(tx_t *tx) { tx_release(tx, true); }

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_tx_dma_counters(tx_t *tx, int64_t *out) {
  if (Moonbit_array_length(out) < COUNTER_COUNT) {
    abort();
  }
  out[COUNTER_DMA_BLOCKS_SENT] = tx->dma_blocks_sent;
  out[COUNTER_DMA_UNDERFLOWS] = tx->dma_underflows;
}

// The input: one RX channel, 16-bit mono. ESP-IDF overwrites the oldest DMA
// buffer when nobody reads, so an unread input keeps the latest audio.
typedef struct {
  i2s_chan_handle_t handle;  // NULL when closed
} rx_t;

static void rx_finalize(void *self) { release_channel(&((rx_t *)self)->handle, true); }

static bool valid_input_pin(int32_t pin) {
  return pin >= 0 && pin < GPIO_NUM_MAX && GPIO_IS_VALID_GPIO(pin);
}

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_i2s_rx_new(void) {
  rx_t *rx = moonbit_make_external_object(rx_finalize, sizeof(rx_t));
  rx->handle = NULL;
  return rx;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_rx_start(rx_t *rx, int32_t port,
                                                        int32_t sample_rate,
                                                        int32_t block_frames,
                                                        int32_t dma_blocks, int32_t bclk,
                                                        int32_t ws, int32_t din) {
  if (!valid_output_pin(bclk) || !valid_output_pin(ws) || !valid_input_pin(din)) {
    return ESP_ERR_INVALID_ARG;
  }
  i2s_chan_config_t chan_cfg = I2S_CHANNEL_DEFAULT_CONFIG((i2s_port_t)port, I2S_ROLE_MASTER);
  chan_cfg.dma_desc_num = (uint32_t)dma_blocks;
  chan_cfg.dma_frame_num = (uint32_t)block_frames;
  i2s_chan_handle_t handle = NULL;
  esp_err_t err = i2s_new_channel(&chan_cfg, NULL, &handle);
  if (err != ESP_OK) {
    return err;
  }

  i2s_std_config_t std_cfg = {
      .clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG((uint32_t)sample_rate),
      .slot_cfg =
          I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_MONO),
      .gpio_cfg =
          {
              .mclk = I2S_GPIO_UNUSED,
              .bclk = (gpio_num_t)bclk,
              .ws = (gpio_num_t)ws,
              .dout = I2S_GPIO_UNUSED,
              .din = (gpio_num_t)din,
              .invert_flags = {.mclk_inv = false, .bclk_inv = false, .ws_inv = false},
          },
  };
  // 24-bit microphones (INMP441) need 64 BCLK per frame. The hardware keeps
  // the first 16 bits, the most significant, of each 32-bit slot.
  std_cfg.slot_cfg.slot_bit_width = I2S_SLOT_BIT_WIDTH_32BIT;
  std_cfg.slot_cfg.ws_width = 32;
  std_cfg.slot_cfg.left_align = true;
  std_cfg.slot_cfg.slot_mask = I2S_STD_SLOT_LEFT;
  err = i2s_channel_init_std_mode(handle, &std_cfg);
  if (err == ESP_OK) {
    err = i2s_channel_enable(handle);
  }
  if (err != ESP_OK) {
    i2s_del_channel(handle);
    return err;
  }
  rx->handle = handle;
  return ESP_OK;
}

// Frames read (all of them unless a DMA buffer did not arrive within
// `timeout_ms`), or the negated esp_err_t.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_rx_read(rx_t *rx, int16_t *samples,
                                                       int32_t frames, int32_t timeout_ms) {
  size_t bytes_read = 0;
  esp_err_t err = i2s_channel_read(rx->handle, samples, (size_t)frames * sizeof(int16_t),
                                   &bytes_read, (uint32_t)timeout_ms);
  return err == ESP_OK || err == ESP_ERR_TIMEOUT ? (int32_t)(bytes_read / sizeof(int16_t)) : -err;
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_rx_close(rx_t *rx) {
  release_channel(&rx->handle, true);
}
