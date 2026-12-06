# ESP-IDF C implementations of this MoonBit module's hardware bindings
# (esp/, i2s/, edges/).
#
# Components listed in REQUIRES provide symbols bound directly by `extern "c"`
# in MoonBit (esp/esp.mbt: esp_random, esp_get_*_heap_size, esp_timer_get_time)
# and `moonbit.h`. Add any ESP-IDF component here when binding its C functions
# directly from MoonBit.
get_filename_component(module_dir "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)

idf_component_register(
  SRCS
    "${module_dir}/edges/esp_idf.c"
    "${module_dir}/esp/esp_idf.c"
    "${module_dir}/i2s/esp_idf.c"
  REQUIRES moonbit esp_hw_support esp_system esp_timer
  PRIV_REQUIRES esp_driver_gpio esp_driver_i2s esp_driver_pcnt freertos)
