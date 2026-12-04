# Board checklist

Record pass or fail for each item, together with `just doctor` output, in a
new file under [hardware-validation/](hardware-validation/).

1. `just flash blink` ends with `Hard resetting via RTS pin...`, and the serial
   log shows `blink: GPIO21, 3 flashes per 2000 ms`, then one `cycle N` line every
   2 s.
2. **LED, by eye:** three short flashes close together, then about 1.5 s dark;
   repeats every 2 s. If you instead see a mostly lit LED with three short dark
   gaps, the LED is not active low: report it.
3. Change `pattern` in `cmd/blink/main.mbt` (for example add a fourth
   flash and shorten the last pause), `just flash blink`: the LED follows the
   new pattern.
4. Press RESET, then unplug and replug USB: the pattern resumes and the log
   restarts at `cycle 0`.
5. Leave it running for 10 minutes: no reboot, no watchdog message,
   `free_heap` the same on every line.
6. `just flash hello`, open the monitor, press RESET: the log contains
   `reference check: OK`, `heap check: OK` and `MoonBit exited: 0`.

GPIO21 is also the chip select of the Sense board's microSD slot. With a card
inserted, the LED lighting (pin low) selects the card; nothing clocks the SPI
bus, so it should be harmless, but leave the slot empty while testing.
