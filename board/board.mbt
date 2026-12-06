// How this repository wires the XIAO ESP32-S3 Sense. docs/audio.md has the
// wiring diagram.

///|
/// The MAX98357A amplifier: BCLK on D8 (GPIO7), LRC/WS on D9 (GPIO8), DIN on
/// D10 (GPIO9). These are also the Sense board's microSD SPI pins; leave the
/// card slot empty.
pub let max98357a : @i2s.Pins = { bclk: 7, ws: 8, dout: 9, }

///|
/// I2S pins for `cmd/i2s_loopback`, which reads DOUT back inside the chip:
/// D3 (GPIO4), D4 (GPIO5), D5 (GPIO6). Keep them unconnected while it runs.
pub let loopback_test : @i2s.Pins = { bclk: 4, ws: 5, dout: 6, }
