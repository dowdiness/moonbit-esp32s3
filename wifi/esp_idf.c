// ESP-IDF implementation of wifi.mbt: a Wi-Fi station that reconnects whenever
// it loses the access point.
#include <stdint.h>
#include <string.h>

#include "esp_err.h"
#include "esp_event.h"
#include "esp_netif.h"
#include "esp_wifi.h"
#include "freertos/FreeRTOS.h"
#include "freertos/event_groups.h"
#include "nvs_flash.h"

// pdMS_TO_TICKS overflows after 71 minutes.
_Static_assert(configTICK_RATE_HZ == 1000, "the timeout in milliseconds is one in ticks");

#define GOT_IP_BIT BIT0

static EventGroupHandle_t status;

static void on_event(void *arg, esp_event_base_t base, int32_t id, void *data) {
  (void)arg;
  (void)data;
  if (base == WIFI_EVENT && (id == WIFI_EVENT_STA_START || id == WIFI_EVENT_STA_DISCONNECTED)) {
    esp_wifi_connect();
  } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
    xEventGroupSetBits(status, GOT_IP_BIT);
  }
}

int32_t moonbit_esp32s3_wifi_connect(const uint8_t *ssid, int32_t ssid_len,
                                     const uint8_t *password, int32_t password_len,
                                     int32_t timeout_ms) {
  wifi_config_t config = {0};
  if (status != NULL) {
    return ESP_ERR_INVALID_STATE;
  }
  if (ssid_len < 1 || ssid_len > (int32_t)sizeof(config.sta.ssid) || password_len < 0 ||
      password_len > (int32_t)sizeof(config.sta.password)) {
    return ESP_ERR_INVALID_ARG;
  }
  memcpy(config.sta.ssid, ssid, (size_t)ssid_len);
  memcpy(config.sta.password, password, (size_t)password_len);
  config.sta.threshold.authmode = password_len > 0 ? WIFI_AUTH_WPA2_PSK : WIFI_AUTH_OPEN;

  status = xEventGroupCreate();
  if (status == NULL) {
    return ESP_ERR_NO_MEM;
  }
  // Holds radio calibration data.
  esp_err_t err = nvs_flash_init();
  if (err == ESP_OK) {
    err = esp_netif_init();
  }
  if (err == ESP_OK) {
    err = esp_event_loop_create_default();
  }
  if (err == ESP_OK && esp_netif_create_default_wifi_sta() == NULL) {
    err = ESP_ERR_NO_MEM;
  }
  if (err == ESP_OK) {
    wifi_init_config_t init = WIFI_INIT_CONFIG_DEFAULT();
    err = esp_wifi_init(&init);
  }
  if (err == ESP_OK) {
    err = esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, on_event, NULL);
  }
  if (err == ESP_OK) {
    err = esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP, on_event, NULL);
  }
  if (err == ESP_OK) {
    // The program carries the network's credentials; do not copy them to flash.
    err = esp_wifi_set_storage(WIFI_STORAGE_RAM);
  }
  if (err == ESP_OK) {
    err = esp_wifi_set_mode(WIFI_MODE_STA);
  }
  if (err == ESP_OK) {
    err = esp_wifi_set_config(WIFI_IF_STA, &config);
  }
  if (err == ESP_OK) {
    err = esp_wifi_start();
  }
  if (err == ESP_OK) {
    // Modem sleep delays incoming packets by up to a beacon interval, 100 ms.
    err = esp_wifi_set_ps(WIFI_PS_NONE);
  }
  if (err != ESP_OK) {
    return err;
  }
  EventBits_t bits =
      xEventGroupWaitBits(status, GOT_IP_BIT, pdFALSE, pdTRUE, (TickType_t)timeout_ms);
  return bits & GOT_IP_BIT ? ESP_OK : ESP_ERR_TIMEOUT;
}
