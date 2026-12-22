// ESP-IDF implementation of the `moonbit_esp32s3_*` functions esp.mbt binds.
// Compiled into the firmware by components/moonbit_esp32s3/CMakeLists.txt.
#include <stdint.h>

#include "driver/gpio.h"
#include "esp_err.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

// sleep_ms passes milliseconds straight to vTaskDelay; firmware/sdkconfig.defaults
// sets the tick to 1 ms.
_Static_assert(configTICK_RATE_HZ == 1000, "moonbit_esp32s3_sleep_ms needs a 1 ms FreeRTOS tick");

int32_t moonbit_esp32s3_gpio_output(int32_t pin, int32_t high) {
  // ESP-IDF's GPIO_IS_VALID_* macros shift 1ULL by the pin number, so a pin of
  // 64 or more wraps onto a real pin (99 configured GPIO35): check the range
  // first.
  if (pin < 0 || pin >= GPIO_NUM_MAX || !GPIO_IS_VALID_OUTPUT_GPIO(pin)) {
    return ESP_ERR_INVALID_ARG;
  }
  esp_err_t err = gpio_reset_pin((gpio_num_t)pin);
  if (err == ESP_OK) {
    err = gpio_set_level((gpio_num_t)pin, high != 0);
  }
  if (err == ESP_OK) {
    err = gpio_set_direction((gpio_num_t)pin, GPIO_MODE_OUTPUT);
  }
  return err;
}

// gpio_set_level fails only for a pin that is not an output, which an
// OutputPin never holds.
void moonbit_esp32s3_gpio_write(int32_t pin, int32_t high) {
  ESP_ERROR_CHECK(gpio_set_level((gpio_num_t)pin, high != 0));
}

int32_t moonbit_esp32s3_gpio_input(int32_t pin, int32_t pull_up, int32_t pull_down) {
  if (pin < 0 || pin >= GPIO_NUM_MAX || !GPIO_IS_VALID_GPIO(pin)) {
    return ESP_ERR_INVALID_ARG;
  }
  gpio_config_t config = {
      .pin_bit_mask = 1ULL << pin,
      .mode = GPIO_MODE_INPUT,
      .pull_up_en = pull_up ? GPIO_PULLUP_ENABLE : GPIO_PULLUP_DISABLE,
      .pull_down_en = pull_down ? GPIO_PULLDOWN_ENABLE : GPIO_PULLDOWN_DISABLE,
      .intr_type = GPIO_INTR_DISABLE,
  };
  esp_err_t err = gpio_reset_pin((gpio_num_t)pin);
  return err == ESP_OK ? gpio_config(&config) : err;
}

int32_t moonbit_esp32s3_gpio_read(int32_t pin) { return gpio_get_level((gpio_num_t)pin); }

void moonbit_esp32s3_sleep_ms(int32_t ms) { vTaskDelay((TickType_t)ms); }

// ESP-IDF's FreeRTOS counts stack high-water mark (minimum free stack since
// task start) in bytes.
int32_t moonbit_esp32s3_min_free_stack_bytes(void) {
  return (int32_t)uxTaskGetStackHighWaterMark(NULL);
}
