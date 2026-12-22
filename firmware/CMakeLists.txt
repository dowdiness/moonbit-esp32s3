cmake_minimum_required(VERSION 3.16)

set(MOONBIT_PROGRAM "cmd/blink" CACHE STRING
  "MoonBit executable package the firmware runs, relative to the module root")
get_filename_component(MOONBIT_MODULE_DIR "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)

# Keep the generated sdkconfig with the rest of the build output; the
# configuration's source is sdkconfig.defaults.
set(SDKCONFIG "${CMAKE_BINARY_DIR}/sdkconfig")

# Build only what main requires (and ESP-IDF's common components), not every
# component in ESP-IDF.
set(COMPONENTS main)

list(APPEND EXTRA_COMPONENT_DIRS "${MOONBIT_MODULE_DIR}/components")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)

# A program that needs more than main's components and sdkconfig.defaults adds
# to EXTRA_COMPONENT_DIRS, COMPONENTS and SDKCONFIG_DEFAULTS in a firmware.cmake
# of its own. (`just qemu` passes SDKCONFIG_DEFAULTS.)
if(NOT SDKCONFIG_DEFAULTS)
  set(SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/sdkconfig.defaults")
endif()
include("${MOONBIT_MODULE_DIR}/${MOONBIT_PROGRAM}/firmware.cmake" OPTIONAL)
# Components from the registry are pinned in their idf_component.yml, so the
# lock file adds nothing and stays with the build output.
idf_build_set_property(DEPENDENCIES_LOCK "${CMAKE_BINARY_DIR}/dependencies.lock")

set(idf_version "${IDF_VERSION_MAJOR}.${IDF_VERSION_MINOR}.${IDF_VERSION_PATCH}")
if(NOT idf_version VERSION_EQUAL 5.4.1)
  message(FATAL_ERROR "ESP-IDF ${idf_version} found at $ENV{IDF_PATH}; this project pins 5.4.1.")
endif()

project(moonbit_esp32s3)
