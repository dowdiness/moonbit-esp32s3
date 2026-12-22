# Read by firmware/CMakeLists.txt when it builds this program.
list(APPEND EXTRA_COMPONENT_DIRS
  "${MOONBIT_MODULE_DIR}/components/optional/moonbit_esp32s3_net"
  "${CMAKE_CURRENT_LIST_DIR}/firmware/live_voice_config")
# Without esp_psram in the build its CONFIG_SPIRAM options do not exist.
list(APPEND COMPONENTS moonbit_esp32s3_net live_voice_config esp_psram)
list(APPEND SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/firmware/sdkconfig.defaults")
