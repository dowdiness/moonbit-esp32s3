idf_component_register(
  SRCS "app_main.c"
  PRIV_REQUIRES moonbit moonbit_esp32s3)

moonbit_add_program(${COMPONENT_LIB} PACKAGE_DIR "${MOONBIT_MODULE_DIR}/${MOONBIT_PROGRAM}")
