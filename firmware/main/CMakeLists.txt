# The ESP-IDF side of this module's MoonBit packages: each package that binds
# ESP-IDF keeps it in its own esp_idf.c.
idf_component_register(
  SRCS "app_main.c"
    "${MOONBIT_MODULE_DIR}/edges/esp_idf.c"
    "${MOONBIT_MODULE_DIR}/esp/esp_idf.c"
    "${MOONBIT_MODULE_DIR}/i2s/esp_idf.c"
  PRIV_REQUIRES moonbit esp_driver_gpio esp_driver_i2s esp_driver_pcnt esp_hw_support esp_system
    esp_timer freertos)

moonbit_add_program(${COMPONENT_LIB} PACKAGE_DIR "${MOONBIT_MODULE_DIR}/${MOONBIT_PROGRAM}")
