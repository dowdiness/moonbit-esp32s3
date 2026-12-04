# cmake -DMOON=<moon> -DPACKAGE_DIR=<dir> -DTARGET_DIR=<dir>
#       -DOUTPUT_C=<file> -P generate_c.cmake
#
# Builds the MoonBit executable package with `moon build`, which resolves its
# dependencies and skips unchanged work, then copies the C generated next to
# the executable to OUTPUT_C. configure_file leaves OUTPUT_C untouched when the
# content is the same, so an unchanged program is not recompiled.
#
# Only stdout is captured: it holds the artifact list ("<package>  native
# <path>.exe"), while moon's diagnostics stay on stderr for the user. The host
# executable moon links is not used; linking it checks that the package still
# builds for the host.

execute_process(
  COMMAND "${MOON}" -C "${PACKAGE_DIR}" build --target native --release --quiet
    --target-dir "${TARGET_DIR}" "${PACKAGE_DIR}"
  OUTPUT_VARIABLE moon_output
  COMMAND_ERROR_IS_FATAL ANY)

if(NOT moon_output MATCHES " native +([^\n]+)\\.exe")
  message(FATAL_ERROR "no native executable in the output of moon build ${PACKAGE_DIR}:\n${moon_output}")
endif()
configure_file("${CMAKE_MATCH_1}.c" "${OUTPUT_C}" COPYONLY)
