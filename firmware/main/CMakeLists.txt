idf_component_register(
  SRCS "app_main.c" "${MOONBIT_MODULE_DIR}/esp/esp_idf.c"
  PRIV_REQUIRES moonbit esp_driver_gpio esp_hw_support esp_system esp_timer freertos)

moonbit_add_program(${COMPONENT_LIB} PACKAGE_DIR "${MOONBIT_MODULE_DIR}/${MOONBIT_PROGRAM}")
