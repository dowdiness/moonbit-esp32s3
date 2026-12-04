// Runs the MoonBit program in the ESP-IDF main task.
#include <stdio.h>

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

// The MoonBit program's entry point: moonc emits it as C `main`, which
// initializes the runtime (moonbit_runtime_init), runs MoonBit `main` and
// returns 0. ESP-IDF itself defines no `main`.
int main(int argc, char **argv);

// Waits for MoonBit's queued console output (moonbit_port.c).
void moonbit_esp32s3_console_flush(void);

void app_main(void) {
  printf("Starting MoonBit runtime...\n");
  int status = main(0, NULL);
  moonbit_esp32s3_console_flush();
  printf("MoonBit exited: %d\n", status);
  // Returning ends the main task; size CONFIG_ESP_MAIN_TASK_STACK_SIZE with this.
  printf("main task stack never used: %u bytes\n", (unsigned)uxTaskGetStackHighWaterMark(NULL));
}
