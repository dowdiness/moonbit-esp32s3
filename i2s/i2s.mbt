// I2S audio output on the ESP32-S3: one standard-mode (Philips) TX channel,
// 16-bit stereo, the chip as master, no MCLK. It moves PCM blocks and knows
// nothing about what they sound like.
//
// `Output` handles normal playback; `Loopback` adds an internal RX path reading
// DOUT back inside the chip for hardware self-testing. Both start running on
// creation and stop/release on `close` (or automatically on scope exit via
// `with_output` / `with_loopback`).

///|
/// GPIO numbers of an I2S output.
#derive(Debug, Eq)
pub(all) struct Pins {
  bclk : Int32
  ws : Int32
  dout : Int32
}

///|
/// Why an I2S configuration was rejected.
#derive(Debug, Eq)
pub(all) suberror ConfigError {
  InvalidPort(Int32)
  InvalidSampleRate(Int32)
  InvalidBlockFrames(Int32)
  InvalidDmaBlocks(Int32)
  DuplicatePins(Pins)
}

///|
pub impl Show for ConfigError with fn output(self, logger) {
  let message = match self {
    InvalidPort(port) => "I2S port \{port} (the ESP32-S3 has 0 and 1)"
    InvalidSampleRate(rate) => "sample rate \{rate} Hz"
    InvalidBlockFrames(frames) => "block of \{frames} frames (1 to 1023)"
    InvalidDmaBlocks(blocks) => "DMA ring of \{blocks} blocks (2 to 16)"
    DuplicatePins(pins) =>
      "pins BCLK \{pins.bclk}, WS \{pins.ws}, DOUT \{pins.dout} are not distinct"
  }
  logger.write_string(message)
}

///|
/// Validated 16-bit stereo I2S configuration.
pub struct Config {
  port : Int32
  sample_rate : Int32
  block_frames : Int32
  dma_blocks : Int32
  pins : Pins
}

///|
/// A block is the unit of every write; the DMA ring holds `dma_blocks` of
/// them, so the output plays up to that many blocks behind the latest write.
pub fn Config::Config(
  sample_rate~ : Int32,
  block_frames~ : Int32,
  pins~ : Pins,
  port~ : Int32 = 0,
  dma_blocks~ : Int32 = 4,
) -> Config raise ConfigError {
  guard port == 0 || port == 1 else { raise InvalidPort(port) }
  guard sample_rate > 0 else { raise InvalidSampleRate(sample_rate) }
  guard block_frames >= 1 && block_frames <= 1023 else {
    raise InvalidBlockFrames(block_frames)
  }
  guard dma_blocks >= 2 && dma_blocks <= 16 else {
    raise InvalidDmaBlocks(dma_blocks)
  }
  guard pins.bclk != pins.ws && pins.bclk != pins.dout && pins.ws != pins.dout else {
    raise DuplicatePins(pins)
  }
  { port, sample_rate, block_frames, dma_blocks, pins, }
}

///|
pub fn Config::block_duration_us(self : Config) -> Double {
  self.block_frames.to_double() * 1_000_000.0 / self.sample_rate.to_double()
}

///|
pub fn Config::ring_duration_us(self : Config) -> Double {
  self.block_duration_us() * self.dma_blocks.to_double()
}

///|
/// Nearest whole number of blocks covering `seconds` seconds (at least 1 when
/// `seconds > 0`). Useful for timed benchmarks and report windows.
pub fn Config::blocks_for_seconds(self : Config, seconds : Int32) -> Int32 {
  guard seconds >= 0 else {
    abort("blocks_for_seconds: negative duration \{seconds}")
  }
  if seconds == 0 {
    return 0
  }
  (seconds.to_double() *
  self.sample_rate.to_double() /
  self.block_frames.to_double())
  .round()
  .to_int()
  .max(1)
}

///|
pub impl Show for Config with fn output(self, logger) {
  logger.write_string(
    "sample_rate=\{self.sample_rate} block_frames=\{self.block_frames} block_us=\{self.block_duration_us().round().to_int()} dma_blocks=\{self.dma_blocks} ring_us=\{self.ring_duration_us().round().to_int()}",
  )
}

///|
/// A driver call that failed.
#derive(Debug, Eq)
pub(all) enum Operation {
  Start
  Write
  Read
  Close
}

///|
pub impl Show for Operation with fn output(self, logger) {
  logger.write_string(
    match self {
      Start => "start"
      Write => "write"
      Read => "read"
      Close => "close"
    },
  )
}

///|
/// `esp_err_t` ESP_ERR_INVALID_STATE.
const ESP_ERR_INVALID_STATE : Int32 = 0x103

///|
#derive(Debug, Eq)
pub(all) suberror I2sError {
  /// The channel was already closed.
  WrongState(Operation)
  /// ESP-IDF returned this error.
  DriverError(operation~ : Operation, error~ : @esp.EspError)
  /// A write or read got a block whose frame count differs from `config.block_frames`.
  BlockSizeMismatch(expected~ : Int32, actual~ : Int32)
  /// The DMA ring did not free a buffer in time; `written_frames` of
  /// `requested_frames` frames went out.
  WriteTimeout(written_frames~ : Int32, requested_frames~ : Int32)
}

///|
pub impl Show for I2sError with fn output(self, logger) {
  let message = match self {
    WrongState(operation) => "I2S \{operation}: channel in the wrong state"
    DriverError(operation~, error~) => "I2S \{operation}: \{error}"
    BlockSizeMismatch(expected~, actual~) =>
      "I2S block of \{actual} frames, configuration expects \{expected}"
    WriteTimeout(written_frames~, requested_frames~) =>
      "I2S write: timed out after \{written_frames} of \{requested_frames} frames"
  }
  logger.write_string(message)
}

///|
/// The C channel object (esp_idf.c), freed by the MoonBit runtime; freeing an
/// open channel releases it.
priv type Tx

///|
extern "c" fn tx_new() -> Tx = "moonbit_esp32s3_i2s_tx_new"

///|
#borrow(tx)
extern "c" fn tx_start(
  tx : Tx,
  port : Int32,
  sample_rate : Int32,
  block_frames : Int32,
  dma_blocks : Int32,
  bclk : Int32,
  ws : Int32,
  dout : Int32,
  loopback : Bool,
) -> Int32 = "moonbit_esp32s3_i2s_tx_start"

///|
#borrow(tx, samples)
extern "c" fn tx_write(
  tx : Tx,
  samples : FixedArray[Int16],
  frames : Int32,
) -> Int32 = "moonbit_esp32s3_i2s_tx_write"

///|
#borrow(tx, samples)
extern "c" fn tx_read_loopback(
  tx : Tx,
  samples : FixedArray[Int16],
  frames : Int32,
) -> Int32 = "moonbit_esp32s3_i2s_tx_read_loopback"

///|
#borrow(tx)
extern "c" fn tx_close(tx : Tx) -> Int32 = "moonbit_esp32s3_i2s_tx_close"

///|
#borrow(tx, out)
extern "c" fn tx_dma_counters(tx : Tx, out : FixedArray[Int64]) -> Unit = "moonbit_esp32s3_i2s_tx_dma_counters"

///|
/// Values `tx_dma_counters` writes, in esp_idf.c's order.
const COUNTER_COUNT : Int32 = 2

///|
priv struct Channel {
  tx : Tx
  config : Config
  /// Reused by every `dma_counters` call, so reading counters allocates no array.
  counters : FixedArray[Int64]
}

///|
fn check(operation : Operation, code : Int32) -> Unit raise I2sError {
  guard code != 0 else { return }
  if code == ESP_ERR_INVALID_STATE {
    raise WrongState(operation)
  }
  raise DriverError(operation~, error=@esp.EspError(code))
}

///|
fn Channel::start(config : Config, loopback~ : Bool) -> Channel raise I2sError {
  let tx = tx_new()
  check(
    Start,
    tx_start(
      tx,
      config.port,
      config.sample_rate,
      config.block_frames,
      config.dma_blocks,
      config.pins.bclk,
      config.pins.ws,
      config.pins.dout,
      loopback,
    ),
  )
  { tx, config, counters: FixedArray::make(COUNTER_COUNT, 0L), }
}

///|
fn Channel::write(
  self : Channel,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  let frames = block.frame_count()
  let expected = self.config.block_frames
  guard frames == expected else {
    raise BlockSizeMismatch(expected~, actual=frames)
  }
  let result = tx_write(self.tx, block.interleaved_samples(), frames)
  guard result >= 0 else { check(Write, -result) }
  guard result == frames else {
    raise WriteTimeout(written_frames=result, requested_frames=frames)
  }
}

///|
fn Channel::read_loopback(
  self : Channel,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  let frames = block.frame_count()
  let expected = self.config.block_frames
  guard frames == expected else {
    raise BlockSizeMismatch(expected~, actual=frames)
  }
  check(Read, tx_read_loopback(self.tx, block.interleaved_samples(), frames))
}

///|
fn Channel::close(self : Channel) -> Unit raise I2sError {
  check(Close, tx_close(self.tx))
}

///|
/// Monotonic DMA interrupt counters since the channel started.
#derive(Debug, Eq)
pub(all) struct DmaCounters {
  /// DMA blocks the peripheral finished sending, silent ones included.
  blocks_sent : Int64
  /// Blocks that finished playing while every DMA buffer was waiting for a
  /// write: underflows, played as silence.
  underflows : Int64
}

///|
pub impl Sub for DmaCounters with fn sub(self, other) {
  {
    blocks_sent: self.blocks_sent - other.blocks_sent,
    underflows: self.underflows - other.underflows,
  }
}

///|
pub impl Show for DmaCounters with fn output(self, logger) {
  logger.write_string("sent=\{self.blocks_sent} underflows=\{self.underflows}")
}

///|
fn Channel::dma_counters(self : Channel) -> DmaCounters {
  let out = self.counters
  tx_dma_counters(self.tx, out)
  { blocks_sent: out[0], underflows: out[1], }
}

///|
/// A running I2S TX output channel: DMA plays silence until the first write.
pub struct Output {
  config : Config
  priv channel : Channel
}

///|
/// Open and start an I2S output channel.
pub fn Output::start(config : Config) -> Output raise I2sError {
  let channel = Channel::start(config, loopback=false)
  { config, channel, }
}

///|
/// Start an I2S output channel, run `body`, and always close the channel on
/// return or error.
pub fn[T] Output::with_output(
  config : Config,
  body : (Output) -> T raise,
) -> T raise {
  let output = Output::start(config)
  let result = {
    errdefer (output.close() catch { _ => () })
    body(output)
  }
  output.close()
  result
}

///|
/// Copy `block` into the DMA ring, waiting for a free buffer if the ring is
/// full. `block` can be refilled as soon as this returns: DMA never reads it.
pub fn Output::write(
  self : Output,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  self.channel.write(block)
}

///|
pub fn Output::dma_counters(self : Output) -> DmaCounters {
  self.channel.dma_counters()
}

///|
/// Stop BCLK, WS and DMA and release the channel and its pins.
pub fn Output::close(self : Output) -> Unit raise I2sError {
  self.channel.close()
}

///|
/// A running I2S TX channel paired with an internal RX path reading DOUT back
/// inside the chip, for hardware loopback verification.
pub struct Loopback {
  config : Config
  priv channel : Channel
}

///|
/// Open and start an I2S loopback channel.
pub fn Loopback::start(config : Config) -> Loopback raise I2sError {
  let channel = Channel::start(config, loopback=true)
  { config, channel, }
}

///|
/// Start an I2S loopback channel, run `body`, and always close it on return
/// or error.
pub fn[T] Loopback::with_loopback(
  config : Config,
  body : (Loopback) -> T raise,
) -> T raise {
  let loopback = Loopback::start(config)
  let result = {
    errdefer (loopback.close() catch { _ => () })
    body(loopback)
  }
  loopback.close()
  result
}

///|
pub fn Loopback::write(
  self : Loopback,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  self.channel.write(block)
}

///|
/// Wait for the next `block.frame_count()` frames DOUT sent.
pub fn Loopback::read(
  self : Loopback,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  self.channel.read_loopback(block)
}

///|
pub fn Loopback::dma_counters(self : Loopback) -> DmaCounters {
  self.channel.dma_counters()
}

///|
pub fn Loopback::close(self : Loopback) -> Unit raise I2sError {
  self.channel.close()
}
