// I2S audio output on the ESP32-S3: one standard-mode (Philips) TX channel,
// 16-bit stereo, the chip as master, no MCLK. It moves PCM blocks and knows
// nothing about what they sound like.
//
// A channel is `Stopped` or `Running`; `Config::open` gives a `Stopped` one,
// and only `Running` can write. MoonBit has no linear types, so a stale
// `Stopped` or `Running` value can still be used after a transition; the C
// side tracks the real state and such calls fail with `WrongState`.

///|
/// GPIO numbers of an I2S output.
#derive(Debug, Eq)
pub(all) struct Pins {
  bclk : Int32
  ws : Int32
  dout : Int32
}

///|
/// Why a configuration was rejected.
#derive(Debug, Eq)
pub(all) suberror ConfigError {
  Port(Int32)
  SampleRate(Int32)
  BlockFrames(Int32)
  DmaBlocks(Int32)
  PinsNotDistinct(Pins)
}

///|
pub impl Show for ConfigError with fn output(self, logger) {
  let message = match self {
    Port(port) => "I2S port \{port} (the ESP32-S3 has 0 and 1)"
    SampleRate(rate) => "sample rate \{rate} Hz"
    BlockFrames(frames) => "block of \{frames} frames (1 to 1023)"
    DmaBlocks(blocks) => "DMA ring of \{blocks} blocks (2 to 16)"
    PinsNotDistinct(pins) =>
      "pins BCLK \{pins.bclk}, WS \{pins.ws}, DOUT \{pins.dout} are not distinct"
  }
  logger.write_string(message)
}

///|
/// 16-bit stereo.
pub struct Config {
  priv port : Int32
  priv sample_rate : Int32
  priv block_frames : Int32
  priv dma_blocks : Int32
  priv pins : Pins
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
  guard port == 0 || port == 1 else { raise Port(port) }
  guard sample_rate > 0 else { raise SampleRate(sample_rate) }
  guard block_frames >= 1 && block_frames <= 1023 else {
    raise BlockFrames(block_frames)
  }
  guard dma_blocks >= 2 && dma_blocks <= 16 else { raise DmaBlocks(dma_blocks) }
  guard pins.bclk != pins.ws && pins.bclk != pins.dout && pins.ws != pins.dout else {
    raise PinsNotDistinct(pins)
  }
  { port, sample_rate, block_frames, dma_blocks, pins, }
}

///|
pub fn Config::sample_rate(self : Config) -> Int32 {
  self.sample_rate
}

///|
pub fn Config::block_frames(self : Config) -> Int32 {
  self.block_frames
}

///|
pub fn Config::dma_blocks(self : Config) -> Int32 {
  self.dma_blocks
}

///|
pub fn Config::pins(self : Config) -> Pins {
  self.pins
}

///|
pub fn Config::port(self : Config) -> Int32 {
  self.port
}

///|
pub fn Config::block_us(self : Config) -> Double {
  self.block_frames.to_double() * 1_000_000.0 / self.sample_rate.to_double()
}

///|
/// A silent block of the only size `write` accepts.
pub fn Config::new_block(self : Config) -> @pcm.StereoBlock {
  @pcm.StereoBlock(self.block_frames)
}

///|
/// A driver call that failed.
#derive(Debug, Eq)
pub(all) enum Operation {
  Open
  Start
  Write
  Read
  Stop
  Close
}

///|
pub impl Show for Operation with fn output(self, logger) {
  logger.write_string(
    match self {
      Open => "open"
      Start => "start"
      Write => "write"
      Read => "read"
      Stop => "stop"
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
  /// The channel was not in the state the operation needs: the value used
  /// was stale, for example a `Stopped` after its `start`.
  WrongState(Operation)
  /// ESP-IDF returned this `esp_err_t`.
  Driver(Operation, Int32)
  /// A write got a block of another size than the configuration's.
  BlockSize(expected~ : Int32, actual~ : Int32)
  /// The DMA ring did not free a buffer in time; `frames_written` of
  /// `frames` frames went out.
  Timeout(frames_written~ : Int32, frames~ : Int32)
}

///|
pub impl Show for I2sError with fn output(self, logger) {
  let message = match self {
    WrongState(operation) => "I2S \{operation}: channel in the wrong state"
    Driver(operation, code) =>
      "I2S \{operation}: esp_err_t 0x\{code.to_string(radix=16)}"
    BlockSize(expected~, actual~) =>
      "I2S write: block of \{actual} frames, the configuration's is \{expected}"
    Timeout(frames_written~, frames~) =>
      "I2S write: timed out after \{frames_written} of \{frames} frames"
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
extern "c" fn tx_open(
  tx : Tx,
  port : Int32,
  sample_rate : Int32,
  block_frames : Int32,
  dma_blocks : Int32,
  bclk : Int32,
  ws : Int32,
  dout : Int32,
  loopback : Bool,
) -> Int32 = "moonbit_esp32s3_i2s_tx_open"

///|
#borrow(tx)
extern "c" fn tx_start(tx : Tx) -> Int32 = "moonbit_esp32s3_i2s_tx_start"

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
extern "c" fn tx_stop(tx : Tx) -> Int32 = "moonbit_esp32s3_i2s_tx_stop"

///|
#borrow(tx)
extern "c" fn tx_close(tx : Tx) -> Int32 = "moonbit_esp32s3_i2s_tx_close"

///|
#borrow(tx, out)
extern "c" fn tx_stats(tx : Tx, out : FixedArray[Int64]) -> Unit = "moonbit_esp32s3_i2s_tx_stats"

///|
/// Values `tx_stats` writes, in esp_idf.c's order.
const STAT_COUNT : Int32 = 8

///|
/// An open channel and what both of its states need.
priv struct Channel {
  tx : Tx
  config : Config
  /// Reused by every `stats` call, so reading statistics allocates no array.
  stats : FixedArray[Int64]
}

///|
fn check(operation : Operation, code : Int32) -> Unit raise I2sError {
  guard code != 0 else { return }
  if code == ESP_ERR_INVALID_STATE {
    raise WrongState(operation)
  }
  raise Driver(operation, code)
}

///|
/// An open channel with BCLK and WS stopped.
pub struct Stopped {
  priv channel : Channel
}

///|
/// A channel whose DMA is playing: it plays silence until the first write.
pub struct Running {
  priv channel : Channel
}

///|
/// Create and initialize the channel. Pins and clocks are claimed here, but
/// nothing toggles until `start`.
pub fn Config::open(self : Config) -> Stopped raise I2sError {
  self.open_channel(loopback=false)
}

///|
/// `open`, plus an input that reads the DOUT pin back inside the chip, for
/// `Running::read_loopback`. DOUT still drives its pin.
pub fn Config::open_loopback(self : Config) -> Stopped raise I2sError {
  self.open_channel(loopback=true)
}

///|
fn Config::open_channel(
  self : Config,
  loopback~ : Bool,
) -> Stopped raise I2sError {
  let tx = tx_new()
  check(
    Open,
    tx_open(
      tx,
      self.port,
      self.sample_rate,
      self.block_frames,
      self.dma_blocks,
      self.pins.bclk,
      self.pins.ws,
      self.pins.dout,
      loopback,
    ),
  )
  { channel: { tx, config: self, stats: FixedArray::make(STAT_COUNT, 0), }, }
}

///|
pub fn Stopped::config(self : Stopped) -> Config {
  self.channel.config
}

///|
/// Start BCLK, WS and DMA. The DMA buffers start out silent.
pub fn Stopped::start(self : Stopped) -> Running raise I2sError {
  check(Start, tx_start(self.channel.tx))
  { channel: self.channel, }
}

///|
/// Release the channel and its pins. The value cannot be used afterwards.
pub fn Stopped::close(self : Stopped) -> Unit raise I2sError {
  check(Close, tx_close(self.channel.tx))
}

///|
pub fn Running::config(self : Running) -> Config {
  self.channel.config
}

///|
/// Copy `block` into the DMA ring, waiting for a free buffer if the ring is
/// full. `block` can be refilled as soon as this returns: DMA never reads it.
/// A write that cannot finish within twice the ring's duration raises
/// `Timeout` with the frames that did go out.
pub fn Running::write(
  self : Running,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  let frames = block.frames()
  let expected = self.channel.config.block_frames
  guard frames == expected else { raise BlockSize(expected~, actual=frames) }
  let result = tx_write(self.channel.tx, block.samples(), frames)
  guard result >= 0 else { check(Write, -result) }
  guard result == frames else { raise Timeout(frames_written=result, frames~) }
}

///|
/// Wait for the next `block.frames()` frames DOUT sent, as read back by a
/// channel from `open_loopback`; `WrongState(Read)` for any other channel.
pub fn Running::read_loopback(
  self : Running,
  block : @pcm.StereoBlock,
) -> Unit raise I2sError {
  let frames = block.frames()
  let expected = self.channel.config.block_frames
  guard frames == expected else { raise BlockSize(expected~, actual=frames) }
  check(Read, tx_read_loopback(self.channel.tx, block.samples(), frames))
}

///|
/// Stop BCLK, WS and DMA. The output stops where it is, without a fade.
pub fn Running::stop(self : Running) -> Stopped raise I2sError {
  check(Stop, tx_stop(self.channel.tx))
  { channel: self.channel, }
}

///|
/// Transfer counters since `open`, except `write_us_max`, which covers the
/// writes since the previous `stats` call.
#derive(Debug, Eq)
pub(all) struct Stats {
  /// Calls to `write`, including failed ones.
  writes : Int64
  /// Frames copied into the DMA ring.
  frames_written : Int64
  /// Writes that timed out, partial ones included.
  timeouts : Int64
  /// Timed-out writes that had copied some frames.
  partial_writes : Int64
  /// Time spent inside `write`: waiting for a free DMA buffer plus copying.
  write_us_total : Int64
  write_us_max : Int64
  /// DMA buffers (blocks) the peripheral finished sending, silent ones
  /// included. Once playing, each written block is sent once, so over a
  /// window `dma_buffers_sent` grows by the blocks written plus the silent
  /// blocks played (give or take one block of timing).
  dma_buffers_sent : Int64
  /// Blocks that finished playing while every DMA buffer was waiting for a
  /// write: underflows, played as silence. A lower bound: a buffer the writer
  /// starts refilling while it plays is not counted.
  dma_queue_overflows : Int64
}

///|
pub fn Running::stats(self : Running) -> Stats {
  let out = self.channel.stats
  tx_stats(self.channel.tx, out)
  {
    writes: out[0],
    frames_written: out[1],
    timeouts: out[2],
    partial_writes: out[3],
    write_us_total: out[4],
    write_us_max: out[5],
    dma_buffers_sent: out[6],
    dma_queue_overflows: out[7],
  }
}
