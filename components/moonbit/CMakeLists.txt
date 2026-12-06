# The MoonBit native runtime for ESP-IDF: the toolchain's runtime.c, compiled
# as-is, moonbit_port.c in place of the runtime's host-OS files, and
# moonbit_alloc.c, which counts MoonBit's heap use.
idf_component_register(
  SRCS "${MOONBIT_HOME}/lib/runtime/runtime.c" "moonbit_port.c" "moonbit_alloc.c"
  INCLUDE_DIRS "${MOONBIT_HOME}/include"
  PRIV_REQUIRES esp_hw_support esp_system heap)

set_source_files_properties("${MOONBIT_HOME}/lib/runtime/runtime.c" PROPERTIES
  COMPILE_OPTIONS "${MOONBIT_C_OPTIONS}"
  COMPILE_DEFINITIONS "${MOONBIT_C_DEFINITIONS}")
