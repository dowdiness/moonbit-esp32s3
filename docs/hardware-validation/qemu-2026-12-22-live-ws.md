# QEMU, 2026-12-22: the Live API session

`live_api/native/live_session.c` and `live_protocol.c` in a C test program on an emulated
ESP32-S3, over QEMU's Ethernet, against a fake Live API server on the host.
**No board, no Wi-Fi, no TLS, no PSRAM and no Google server were involved**, and
the MoonBit example itself was not run (QEMU has no I2S). The test program is
not in the repository.

- ESP-IDF v5.4.1, `esp_websocket_client` 1.9.0, QEMU `esp_develop_9.0.0_20240606`,
  moon 0.1.20261207.
- Software SHA/AES: QEMU's emulated SHA accelerator crashed QEMU itself during
  the WebSocket handshake.
- Heap poisoning on; the caller on core 1, with the firmware's 8192-byte main
  task stack, of which 4604 bytes were never used.

Three rounds of open, talk, listen, interrupt, disconnect and close, once
directly with the fake server and once through `examples/live_voice/proxy.py`:
145 checks passed and none failed in each, without a restart.

| Checked | Result |
| --- | --- |
| Reply audio, 3 s per reply, compared sample by sample | complete and in order with a 16 KB ring (server faster than playback) and a 120 KB ring |
| User audio, 400 ms per turn | complete and in order at the server |
| Turn end | after the last audio; also when the voice buffer is full and drops voice |
| Voice or a turn's end without a turn, a second start, a start without a session | refused, nothing sent |
| Interrupting a reply being generated, one already sent, and one not yet begun | no sample of the old reply after it; the next reply complete |
| Server closes with 1008 during a turn | reported with its code, audio dropped, reconnected |
| Server closes right after a reply | the reply heard to its last sample, then the close code, then the next session |
| Interrupting such a reply when the next session has already begun | the turn is in the new session; no late news of the old one |
| Access token in the log, with a malformed URI and with a server that hangs up during the handshake | absent; without the log levels `live_session.c` sets, ESP-IDF prints it in both cases |
| Closing right after opening, before the client task has run (core 0 busy for 250 ms) | returns; it hung before `open` waited for that task |
| Closing during a reply | 34 to 46 ms; about 1 s when the socket is idle, because `esp_websocket_client` polls it for 1000 ms at a time |
| Free heap after each round | unchanged, except 256 bytes in the rounds that took 1 s to close. With `CONFIG_LWIP_TCP_MSL=500` those are free after 3 s too: they belong to the TCP connection in TIME_WAIT (120 s by default) |
