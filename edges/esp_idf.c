// ESP-IDF implementation of edges.mbt: one PCNT unit and channel counting
// rising edges of a GPIO. PCNT counters are 16-bit; with accum_count the
// driver's interrupt adds each overflow at HIGH_LIMIT to a software total.
#include <moonbit.h>
#include <stdint.h>
#include <string.h>

#include "driver/pulse_cnt.h"
#include "esp_err.h"

#define HIGH_LIMIT 32767

typedef struct {
  pcnt_unit_handle_t unit;  // NULL when closed
  pcnt_channel_handle_t channel;
} counter_t;

static void counter_release(counter_t *counter) {
  if (counter->unit == NULL) {
    return;
  }
  pcnt_unit_stop(counter->unit);
  pcnt_unit_disable(counter->unit);
  if (counter->channel != NULL) {
    pcnt_del_channel(counter->channel);
  }
  pcnt_del_unit(counter->unit);
  counter->unit = NULL;
  counter->channel = NULL;
}

static void counter_finalize(void *self) { counter_release(self); }

MOONBIT_FFI_EXPORT void *moonbit_esp32s3_edges_new(void) {
  counter_t *counter = moonbit_make_external_object(counter_finalize, sizeof(counter_t));
  memset(counter, 0, sizeof(counter_t));
  return counter;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_open(counter_t *counter, int32_t pin) {
  if (counter->unit != NULL) {
    return ESP_ERR_INVALID_STATE;
  }
  pcnt_unit_config_t unit_config = {
      .low_limit = -1,
      .high_limit = HIGH_LIMIT,
      .flags.accum_count = 1,
  };
  esp_err_t err = pcnt_new_unit(&unit_config, &counter->unit);
  if (err != ESP_OK) {
    counter->unit = NULL;
    return err;
  }
  pcnt_chan_config_t channel_config = {.edge_gpio_num = pin, .level_gpio_num = -1};
  err = pcnt_new_channel(counter->unit, &channel_config, &counter->channel);
  if (err == ESP_OK) {
    err = pcnt_channel_set_edge_action(counter->channel, PCNT_CHANNEL_EDGE_ACTION_INCREASE,
                                       PCNT_CHANNEL_EDGE_ACTION_HOLD);
  }
  if (err == ESP_OK) {
    // accum_count needs the high limit as a watch point.
    err = pcnt_unit_add_watch_point(counter->unit, HIGH_LIMIT);
  }
  if (err == ESP_OK) {
    err = pcnt_unit_enable(counter->unit);
  }
  if (err == ESP_OK) {
    err = pcnt_unit_clear_count(counter->unit);
  }
  if (err == ESP_OK) {
    err = pcnt_unit_start(counter->unit);
  }
  if (err != ESP_OK) {
    counter_release(counter);
  }
  return err;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_clear(counter_t *counter) {
  if (counter->unit == NULL) {
    return ESP_ERR_INVALID_STATE;
  }
  return pcnt_unit_clear_count(counter->unit);
}

// The count, or the negated esp_err_t.
MOONBIT_FFI_EXPORT int64_t moonbit_esp32s3_edges_count(counter_t *counter) {
  if (counter->unit == NULL) {
    return -ESP_ERR_INVALID_STATE;
  }
  int count = 0;
  esp_err_t err = pcnt_unit_get_count(counter->unit, &count);
  return err == ESP_OK ? count : -err;
}

MOONBIT_FFI_EXPORT int32_t moonbit_esp32s3_edges_close(counter_t *counter) {
  if (counter->unit == NULL) {
    return ESP_ERR_INVALID_STATE;
  }
  counter_release(counter);
  return ESP_OK;
}
