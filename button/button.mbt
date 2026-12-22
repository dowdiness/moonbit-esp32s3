// A push button, debounced in software. The program's loop polls it: a button
// is far slower than any loop.

///|
#derive(Debug, Eq)
pub(all) enum Change {
  Pressed
  Released
}

///|
/// Turns the readings of a bouncing contact into presses and releases. The
/// first change counts at once, so a press costs no latency; changes within
/// `settling_time` of it are bounce. A reading that still differs afterwards is
/// the next change.
pub struct Debouncer {
  settling_time : @time.Duration
  priv mut is_pressed : Bool
  priv mut settled_at : @time.Instant
}

///|
/// Starts released.
pub fn Debouncer::Debouncer(
  settling_time~ : @time.Duration = @time.ms(20),
) -> Debouncer {
  {
    settling_time,
    is_pressed: false,
    settled_at: @time.Instant::after_boot(@time.zero),
  }
}

///|
/// What the reading taken at `now` means.
pub fn Debouncer::read(
  self : Debouncer,
  is_pressed : Bool,
  now~ : @time.Instant,
) -> Change? {
  guard is_pressed != self.is_pressed && now >= self.settled_at else {
    return None
  }
  self.is_pressed = is_pressed
  self.settled_at = now.later_by(self.settling_time)
  Some(if is_pressed { Pressed } else { Released })
}

///|
/// A push button between a GPIO and ground, on the chip's own pull-up.
pub struct Button {
  priv pin : @esp.InputPin
  priv debouncer : Debouncer
}

///|
pub fn Button::Button(pin~ : Int32) -> Button raise @esp.EspError {
  { pin: @esp.InputPin(pin~, pull=Up), debouncer: Debouncer(), }
}

///|
/// What happened since the last call, if anything. Call every few
/// milliseconds.
pub fn Button::poll(self : Button) -> Change? {
  let is_pressed = self.pin.level() is Low
  self.debouncer.read(is_pressed, now=@esp.now())
}
