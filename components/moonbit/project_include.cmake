# ESP-IDF includes this file at project level, before any component's
# CMakeLists.txt, so the variables and the function below are visible to every
# component.

find_program(MOONBIT_MOON moon REQUIRED)
# The toolchain installs runtime sources and headers next to bin/moon.
get_filename_component(MOONBIT_HOME "${MOONBIT_MOON}/../.." ABSOLUTE)
if(NOT EXISTS "${MOONBIT_HOME}/lib/runtime/runtime.c")
  message(FATAL_ERROR "${MOONBIT_MOON} has no lib/runtime/runtime.c under ${MOONBIT_HOME}")
endif()

# `moon build --target native` compiles MoonBit C with these flags. MoonBit Int
# arithmetic wraps, which the C relies on -fwrapv for; -ffp-contract=off keeps
# Float/Double results IEEE-exact (no fused multiply-add on the S3's FPU).
set(MOONBIT_C_OPTIONS -fwrapv -fno-strict-aliasing -ffp-contract=off)

# MoonBit's allocations, and only those, go through moonbit_alloc.c's counters.
set(MOONBIT_C_DEFINITIONS malloc=moonbit_esp32s3_malloc free=moonbit_esp32s3_free)

set(MOONBIT_GENERATE_C_SCRIPT "${CMAKE_CURRENT_LIST_DIR}/generate_c.cmake")

# moonbit_add_program(<target> PACKAGE_DIR <dir>)
#
# Compiles the MoonBit executable package in PACKAGE_DIR into <target>, a
# component library. `moon build` runs on every build and decides itself what
# changed; its output stays in the build directory. The program's `main` is
# the C `main` moonc generates; the caller provides `app_main` to run it.
function(moonbit_add_program target)
  cmake_parse_arguments(ARG "" "PACKAGE_DIR" "" ${ARGN})
  get_filename_component(package_name "${ARG_PACKAGE_DIR}" NAME)
  set(generated_c "${CMAKE_CURRENT_BINARY_DIR}/moonbit/${package_name}.c")

  add_custom_target(moonbit_generate_c
    COMMAND "${CMAKE_COMMAND}"
      "-DMOON=${MOONBIT_MOON}"
      "-DPACKAGE_DIR=${ARG_PACKAGE_DIR}"
      "-DTARGET_DIR=${CMAKE_CURRENT_BINARY_DIR}/moon-target"
      "-DOUTPUT_C=${generated_c}"
      -P "${MOONBIT_GENERATE_C_SCRIPT}"
    BYPRODUCTS "${generated_c}"
    COMMENT "moon build ${ARG_PACKAGE_DIR}"
    VERBATIM)

  target_sources(${target} PRIVATE "${generated_c}")
  # The generated C is compiler output: -w as under `moon build`, which passes no
  # warning flags, instead of ESP-IDF's -Wall -Wextra -Werror.
  set_source_files_properties("${generated_c}" PROPERTIES
    COMPILE_OPTIONS "${MOONBIT_C_OPTIONS};-w"
    COMPILE_DEFINITIONS "${MOONBIT_C_DEFINITIONS}")
  add_dependencies(${target} moonbit_generate_c)
endfunction()
