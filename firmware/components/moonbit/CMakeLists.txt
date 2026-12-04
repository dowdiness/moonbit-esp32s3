# The MoonBit native runtime for ESP-IDF: the toolchain's runtime.c, compiled
# as-is, and moonbit_port.c in place of the runtime's host-OS files.
idf_component_register(
  SRCS "${MOONBIT_HOME}/lib/runtime/runtime.c" "moonbit_port.c"
  INCLUDE_DIRS "${MOONBIT_HOME}/include"
  PRIV_REQUIRES esp_hw_support esp_system)

set_source_files_properties("${MOONBIT_HOME}/lib/runtime/runtime.c"
  PROPERTIES COMPILE_OPTIONS "${MOONBIT_C_OPTIONS}")
