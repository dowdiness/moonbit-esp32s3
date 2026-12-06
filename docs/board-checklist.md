# Board checklist

Record pass or fail for each item, together with `just doctor` output, in a
new file under [hardware-validation/](hardware-validation/). Set `ESPPORT` first
(for example `export ESPPORT=COM5`) or pass the port to `just flash` and
`just monitor`.

1. `just flash blink` ends with `Hard resetting via RTS pin...`, and the serial
   log shows `blink: GPIO21, 3 flashes per 2000 ms`, then one `cycle N` line every
   2 s.
2. **LED, by eye:** three short flashes close together, then about 1.5 s dark;
   repeats every 2 s. If you instead see a mostly lit LED with three short dark
   gaps, the LED is not active low: report it.
3. Change `pattern` in `cmd/blink/main.mbt` (for example add a fourth
   flash and shorten the last pause), `just flash blink`: the LED follows the
   new pattern.
4. Press RESET (the button marked R; not B, BOOT), then unplug and replug USB.
   Each time the LED stays dark while RESET is held or USB is out, and the
   pattern resumes within a few seconds. Both also reset the chip's
   USB-Serial/JTAG, so COM5 disappears and returns (about 3 s after a RESET
   press) and the monitor has to be reopened. Output printed before it is
   reopened is lost, so the `blink:` line can be missing and the first `cycle`
   line seen may not be `cycle 0`; its `uptime_ms` is small (under about
   10000) and the cycle numbers start again from there.
5. Leave it running for 10 minutes: no reboot, no watchdog message,
   `free_heap` the same on every line.
6. `just flash hello`, open the monitor, press RESET: the log contains
   `reference check: OK`, `heap check: OK` and `MoonBit exited: 0`.

Without any wiring (D3, D4 and D5 unconnected):

7. `just flash i2s_selftest`, open the monitor, press RESET: every line
   ends in `OK` and the last one is `i2s self-test: OK`.

With a MAX98357A and speaker wired as in [audio.md](audio.md):

8. `just flash audio_tone`: a quiet, steady 440 Hz tone without clicks or
   gaps; the log shows `queue_overflows=0` and `written` equal to `sent`.
9. `just flash examples/moondsp/demo`: the four sections in order, looping
   every 16 s, as described in [audio.md](audio.md#test-on-the-board).
10. Leave the demo running for 10 minutes: no reset, no dropout heard,
   `queue_overflows=0` in every window.

GPIO21 is also the chip select of the Sense board's microSD slot. With a card
inserted, the LED lighting (pin low) selects the card; nothing clocks the SPI
bus, so it should be harmless, but leave the slot empty while testing.

The red LED next to the buttons is the battery charge indicator, not driven by
the firmware. With no battery connected it lights when USB is plugged in and
goes off after about 30 seconds (Seeed's getting-started guide).
