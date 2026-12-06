// ESP-IDF implementation of the I2S output i2s.mbt binds: one standard-mode
// (Philips) TX channel, 16-bit stereo, ESP32-S3 as master, no MCLK.
//
// A channel is a MoonBit external object (moonbit_make_external_object): the
// MoonBit runtime frees it, and its finalizer releases an ESP-IDF channel the
// program never closed. Writes copy the caller's samples into ESP-IDF's DMA
// buffers (i2s_channel_write), so DMA never reads MoonBit memory and a block
// can be refilled as soon as write returns.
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
#include "esp_timer.h"

typedef enum {
  TX_CLOSED,   // no ESP-IDF channel: before open and after close
  TX_READY,    // channel initialized, BCLK and WS stopped
  TX_RUNNING,  // channel enabled, DMA running
} tx_state_t;

typedef struct {
  i2s_chan_handle_t handle;
  i2s_chan_handle_t rx;  // loopback input, or NULL
  tx_state_t state;
  uint32_t write_timeout_ms;
  // Counted in the DMA interrupt.
  volatile uint32_t dma_buffers_sent;
  volatile uint32_t dma_queue_overflows;
  // Counted by write, in the MoonBit task.
  int64_t writes;
  int64_t frames_written;
  int64_t timeouts;
  int64_t partial_writes;
  int64_t write_us_total;
  int64_t write_us_max;  // since the previous stats call
} tx_t;

// Order of the values moonbit_esp32s3_i2s_tx_stats writes; i2s.mbt reads
// them in the same order.
enum {
  STAT_WRITES,
  STAT_FRAMES_WRITTEN,
  STAT_TIMEOUTS,
  STAT_PARTIAL_WRITES,
  STAT_WRITE_US_TOTAL,
  STAT_WRITE_US_MAX,
  STAT_DMA_BUFFERS_SENT,
  STAT_DMA_QUEUE_OVERFLOWS,
  STAT_COUNT,
};

static void tx_release(tx_t *tx) {
  if (tx->state == TX_RUNNING) {
    i2s_channel_disable(tx->handle);
    if (tx->rx != NULL) {
      i2s_channel_disable(tx->rx);
    }
  }
  if (tx->state != TX_CLOSED) {
    i2s_del_channel(tx->handle);
    if (tx->rx != NULL) {
      i2s_del_channel(tx->rx);
    }
  }
  tx->handle = NULL;
  tx->rx = NULL;
  tx->state = TX_CLOSED;
}

// Runs when the MoonBit runtime frees the object.
static void tx_finalize(void *self) { tx_release(self); }

// A finished DMA buffer: one block left the I2S peripheral.
static bool on_sent(i2s_chan_handle_t handle, i2s_event_data_t *event, void *user_ctx) {
  ((tx_t *)user_ctx)->dma_buffers_sent++;
  return false;
}

// ESP-IDF found every DMA buffer sent and none refilled: the output is now
// playing a buffer nobody wrote since it was last played (auto_clear makes
// that silence).
static bool on_send_q_ovf(i2s_chan_handle_t handle, i2s_event_data_t *event,
                          void *user_ctx) {
  ((tx_t *)user_ctx)->dma_queue_overflows++;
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
  tx->state = TX_CLOSED;
  return tx;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_open(tx_t *tx, int32_t port,
                                                       int32_t sample_rate,
                                                       int32_t block_frames,
                                                       int32_t dma_blocks, int32_t bclk,
                                                       int32_t ws, int32_t dout,
                                                       int32_t loopback) {
  if (tx->state != TX_CLOSED) {
    return ESP_ERR_INVALID_STATE;
  }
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
  tx->state = TX_READY;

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
  if (err != ESP_OK) {
    tx_release(tx);
    return err;
  }
  // A write waits for at most one block normally; give it the whole DMA
  // ring twice before calling the output stalled.
  uint32_t ring_ms = (uint32_t)((int64_t)dma_blocks * block_frames * 1000 / sample_rate);
  tx->write_timeout_ms = 2 * ring_ms + 20;
  return ESP_OK;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_start(tx_t *tx) {
  if (tx->state != TX_READY) {
    return ESP_ERR_INVALID_STATE;
  }
  if (tx->rx != NULL) {
    esp_err_t err = i2s_channel_enable(tx->rx);
    if (err != ESP_OK) {
      return err;
    }
  }
  esp_err_t err = i2s_channel_enable(tx->handle);
  if (err == ESP_OK) {
    tx->state = TX_RUNNING;
  } else if (tx->rx != NULL) {
    i2s_channel_disable(tx->rx);
  }
  return err;
}

// Frames written (all of them unless the write timed out), or the negated
// esp_err_t.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_write(tx_t *tx, const int16_t *samples,
                                                        int32_t frames) {
  if (tx->state != TX_RUNNING) {
    return -ESP_ERR_INVALID_STATE;
  }
  size_t bytes = (size_t)frames * 2 * sizeof(int16_t);
  size_t written = 0;
  int64_t start = esp_timer_get_time();
  esp_err_t err = i2s_channel_write(tx->handle, samples, bytes, &written, tx->write_timeout_ms);
  int64_t elapsed = esp_timer_get_time() - start;
  int32_t frames_written = (int32_t)(written / (2 * sizeof(int16_t)));
  tx->writes++;
  tx->frames_written += frames_written;
  tx->write_us_total += elapsed;
  if (elapsed > tx->write_us_max) {
    tx->write_us_max = elapsed;
  }
  if (err == ESP_ERR_TIMEOUT) {
    tx->timeouts++;
    if (frames_written > 0) {
      tx->partial_writes++;
    }
    return frames_written;
  }
  return err == ESP_OK ? frames_written : -err;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_stop(tx_t *tx) {
  if (tx->state != TX_RUNNING) {
    return ESP_ERR_INVALID_STATE;
  }
  esp_err_t err = i2s_channel_disable(tx->handle);
  if (err == ESP_OK && tx->rx != NULL) {
    err = i2s_channel_disable(tx->rx);
  }
  if (err == ESP_OK) {
    tx->state = TX_READY;
  }
  return err;
}

// Fills `samples` with `frames` frames from the loopback input: 0, or an
// esp_err_t (ESP_ERR_TIMEOUT when they did not arrive in time).
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_read_loopback(tx_t *tx, int16_t *samples,
                                                                int32_t frames) {
  if (tx->state != TX_RUNNING || tx->rx == NULL) {
    return ESP_ERR_INVALID_STATE;
  }
  size_t bytes = (size_t)frames * 2 * sizeof(int16_t);
  size_t bytes_read = 0;
  esp_err_t err = i2s_channel_read(tx->rx, samples, bytes, &bytes_read, tx->write_timeout_ms);
  if (err == ESP_OK && bytes_read != bytes) {
    return ESP_ERR_TIMEOUT;
  }
  return err;
}

// Refuses a running channel: DMA would still be reading its buffers.
MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_i2s_tx_close(tx_t *tx) {
  if (tx->state != TX_READY) {
    return ESP_ERR_INVALID_STATE;
  }
  esp_err_t err = i2s_del_channel(tx->handle);
  if (err == ESP_OK) {
    tx->handle = NULL;
    tx->state = TX_CLOSED;
    if (tx->rx != NULL) {
      err = i2s_del_channel(tx->rx);
      tx->rx = NULL;
    }
  }
  return err;
}

MOONBIT_FFI_EXPORT void moonbit_esp32s3_i2s_tx_stats(tx_t *tx, int64_t *out) {
  if (Moonbit_array_length(out) < STAT_COUNT) {
    abort();
  }
  out[STAT_WRITES] = tx->writes;
  out[STAT_FRAMES_WRITTEN] = tx->frames_written;
  out[STAT_TIMEOUTS] = tx->timeouts;
  out[STAT_PARTIAL_WRITES] = tx->partial_writes;
  out[STAT_WRITE_US_TOTAL] = tx->write_us_total;
  out[STAT_WRITE_US_MAX] = tx->write_us_max;
  out[STAT_DMA_BUFFERS_SENT] = tx->dma_buffers_sent;
  out[STAT_DMA_QUEUE_OVERFLOWS] = tx->dma_queue_overflows;
  tx->write_us_max = 0;
}
