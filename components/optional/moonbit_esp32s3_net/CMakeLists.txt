# ESP-IDF C implementations of the network bindings (live_api/, wifi/). Apart from
# moonbit_esp32s3, and out of the directory every firmware loads, because it
# downloads a component from the registry and brings in Wi-Fi and TLS; a program
# asks for it in its firmware.cmake.
get_filename_component(module_dir "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)

idf_component_register(
  SRCS
    "${module_dir}/wifi/esp_idf.c"
    "${module_dir}/live_api/native/live_protocol.c"
    "${module_dir}/live_api/native/live_session.c"
  PRIV_REQUIRES esp_event esp_netif esp_ringbuf esp_wifi freertos heap mbedtls nvs_flash
                esp_websocket_client)
