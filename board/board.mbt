// How this repository wires the XIAO ESP32-S3 Sense. docs/audio.md has the
// wiring diagram.

///|
/// The XIAO ESP32-S3's user LED (USER_LED in Seeed's pin map), on GPIO21.
pub struct UserLed {
  priv pin : @esp.OutputPin
}

///|
/// Starts dark.
pub fn UserLed::UserLed() -> UserLed raise @esp.EspError {
  { pin: @esp.OutputPin(pin=21, initial=High), }
}

///|
/// The LED is wired active-low: it is lit while its pin is low.
pub fn UserLed::set_lit(self : UserLed, lit : Bool) -> Unit {
  self.pin.set_level(if lit { Low } else { High })
}

///|
/// The MAX98357A amplifier: BCLK on D8 (GPIO7), LRC/WS on D9 (GPIO8), DIN on
/// D10 (GPIO9). These are also the Sense board's microSD SPI pins; leave the
/// card slot empty.
pub let amplifier_pins : @i2s.OutputPins = { bclk: 7, ws: 8, dout: 9, }

///|
/// The INMP441 microphone: SCK on D0 (GPIO1), WS on D1 (GPIO2), SD on D2
/// (GPIO3). L/R goes to GND.
pub let microphone_pins : @i2s.InputPins = { bclk: 1, ws: 2, din: 3, }

///|
/// The push-to-talk button, from D7 (GPIO44) to GND. Not D6 (GPIO43): the chip
/// prints its boot log there, against a pressed button.
pub const TALK_BUTTON_PIN : Int32 = 44

///|
/// I2S pins for `cmd/i2s_selftest`, which reads them back inside the chip:
/// D3 (GPIO4), D4 (GPIO5), D5 (GPIO6). Keep them unconnected while it runs.
pub let selftest_pins : @i2s.OutputPins = { bclk: 4, ws: 5, dout: 6, }
