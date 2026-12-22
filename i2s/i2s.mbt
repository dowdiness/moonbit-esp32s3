// I2S audio on the ESP32-S3: standard-mode (Philips) channels, 16-bit samples,
// the chip as master, no MCLK. It moves PCM and knows nothing about what it
// sounds like.
//
// `Output` handles normal playback, stereo; `Loopback` adds an internal RX path
// reading DOUT back inside the chip for hardware self-testing; `Input` records
// a mono microphone. All run from `open` to `close`: write
// `defer output.close()` below the `open`. The chip has two I2S ports: an `Output` on one and an `Input`
// on the other run at independent sample rates.

///|
/// GPIO numbers of an I2S output.
#derive(Debug, Eq)
pub(all) struct OutputPins {
  bclk : Int32
  ws : Int32
  dout : Int32
}

///|
/// GPIO numbers of an I2S input.
#derive(Debug, Eq)
pub(all) struct InputPins {
  bclk : Int32
  ws : Int32
  din : Int32
}

///|
/// Why an I2S configuration was rejected.
#derive(Debug, Eq)
pub(all) suberror ConfigError {
  InvalidPort(Int32)
  InvalidSampleRate(Int32)
  InvalidBlockFrames(Int32)
  InvalidDmaBlocks(Int32)
  /// Two signals share this GPIO.
  PinUsedTwice(Int32)
}

///|
pub impl Show for ConfigError with fn output(self, logger) {
  let message = match self {
    InvalidPort(port) => "I2S port \{port} (the ESP32-S3 has 0 and 1)"
    InvalidSampleRate(rate) => "sample rate \{rate} Hz"
    InvalidBlockFrames(frames) => "block of \{frames} frames (1 to 1023)"
    InvalidDmaBlocks(blocks) => "DMA ring of \{blocks} blocks (2 to 16)"
    PinUsedTwice(pin) => "GPIO\{pin} is used twice"
  }
  logger.write_string(message)
}

///|
fn check_distinct(a : Int32, b : Int32, c : Int32) -> Unit raise ConfigError {
  guard a != b && a != c else { raise PinUsedTwice(a) }
  guard b != c else { raise PinUsedTwice(b) }
}

///|
fn check_format(
  port : Int32,
  sample_rate : Int32,
  block_frames : Int32,
  dma_blocks : Int32,
) -> Unit raise ConfigError {
  guard port == 0 || port == 1 else { raise InvalidPort(port) }
  guard sample_rate > 0 else { raise InvalidSampleRate(sample_rate) }
  guard block_frames >= 1 && block_frames <= 1023 else {
    raise InvalidBlockFrames(block_frames)
  }
  guard dma_blocks >= 2 && dma_blocks <= 16 else {
    raise InvalidDmaBlocks(dma_blocks)
  }
}

///|
/// Validated 16-bit stereo I2S configuration.
pub struct OutputConfig {
  port : Int32
  sample_rate : Int32
  block_frames : Int32
  dma_blocks : Int32
  pins : OutputPins
}

///|
/// A block is the unit of every write; the DMA ring holds `dma_blocks` of
/// them, so the output plays up to that many blocks behind the latest write.
pub fn OutputConfig::OutputConfig(
  sample_rate~ : Int32,
  block_frames~ : Int32,
  pins~ : OutputPins,
  port~ : Int32 = 0,
  dma_blocks~ : Int32 = 4,
) -> OutputConfig raise ConfigError {
  check_format(port, sample_rate, block_frames, dma_blocks)
  check_distinct(pins.bclk, pins.ws, pins.dout)
  { port, sample_rate, block_frames, dma_blocks, pins, }
}

///|
/// How long one block plays.
pub fn OutputConfig::block_duration(self : OutputConfig) -> @time.Duration {
  @time.of_cycles(self.block_frames, hz=self.sample_rate)
}

///|
/// How long a full DMA ring plays: how far the speaker is behind the program.
pub fn OutputConfig::ring_duration(self : OutputConfig) -> @time.Duration {
  @time.of_cycles(self.block_frames * self.dma_blocks, hz=self.sample_rate)
}

///|
/// The number of blocks, at least one, that play for about `duration`.
pub fn OutputConfig::blocks_in(
  self : OutputConfig,
  duration : @time.Duration,
) -> Int32 {
  let frames = duration.cycles(hz=self.sample_rate)
  let block_frames = self.block_frames.to_int64()
  ((frames + block_frames / 2L) / block_frames).to_int().max(1)
}

///|
pub impl Show for OutputConfig with fn output(self, logger) {
  logger.write_string(
    "sample_rate=\{self.sample_rate} block_frames=\{self.block_frames} block=\{self.block_duration()} dma_blocks=\{self.dma_blocks} ring=\{self.ring_duration()}",
  )
}

///|
/// A driver call that failed.
#derive(Debug, Eq)
pub(all) enum Operation {
  Open
  Write
  Read
}

///|
pub impl Show for Operation with fn output(self, logger) {
  logger.write_string(
    match self {
      Open => "open"
      Write => "write"
      Read => "read"
    },
  )
}

///|
#derive(Debug, Eq)
pub(all) suberror ChannelError {
  /// ESP-IDF returned this error.
  DriverError(operation~ : Operation, error~ : @esp.EspError)
  /// The DMA ring did not free a buffer in time; `written_frames` of
  /// `requested_frames` frames went out.
  WriteTimeout(written_frames~ : Int32, requested_frames~ : Int32)
  /// The next frames did not arrive in time: the block has only `read_frames` new
  /// ones of `requested_frames`.
  ReadTimeout(read_frames~ : Int32, requested_frames~ : Int32)
}

///|
pub impl Show for ChannelError with fn output(self, logger) {
  let message = match self {
    DriverError(operation~, error~) => "I2S \{operation}: \{error}"
    WriteTimeout(written_frames~, requested_frames~) =>
      "I2S write: timed out after \{written_frames} of \{requested_frames} frames"
    ReadTimeout(read_frames~, requested_frames~) =>
      "I2S read: timed out after \{read_frames} of \{requested_frames} frames"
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
extern "c" fn tx_close(tx : Tx) -> Unit = "moonbit_esp32s3_i2s_tx_close"

///|
#borrow(tx, out)
extern "c" fn tx_dma_counters(tx : Tx, out : FixedArray[Int64]) -> Unit = "moonbit_esp32s3_i2s_tx_dma_counters"

///|
/// Values `tx_dma_counters` writes, in esp_idf.c's order.
const COUNTER_COUNT : Int32 = 2

///|
priv struct Channel {
  tx : Tx
  config : OutputConfig
  /// Reused by every `dma_counters` call, so reading counters allocates no array.
  counters : FixedArray[Int64]
  mut is_closed : Bool
}

///|
fn check(operation : Operation, code : Int32) -> Unit raise ChannelError {
  guard code != 0 else { return }
  raise DriverError(operation~, error=@esp.EspError(code))
}

///|
/// `result` is a number of frames, or a negated `esp_err_t`.
fn check_read(
  result : Int32,
  requested_frames~ : Int32,
) -> Unit raise ChannelError {
  guard result >= 0 else { check(Read, -result) }
  guard result == requested_frames else {
    raise ReadTimeout(read_frames=result, requested_frames~)
  }
}

///|
fn Channel::open(
  config : OutputConfig,
  loopback~ : Bool,
) -> Channel raise ChannelError {
  let tx = tx_new()
  check(
    Open,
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
  {
    tx,
    config,
    counters: FixedArray::make(COUNTER_COUNT, 0L),
    is_closed: false,
  }
}

///|
fn Channel::check_open(self : Channel) -> Unit {
  guard !self.is_closed else { abort("the I2S channel is closed") }
}

///|
/// The frames of a block that an open channel can take. Anything else is a
/// mistake in the program.
fn Channel::frames_of(self : Channel, block : @pcm.StereoBlock) -> Int32 {
  self.check_open()
  let frames = block.frame_count()
  guard frames == self.config.block_frames else {
    abort(
      "I2S block of \{frames} frames, configuration has \{self.config.block_frames}",
    )
  }
  frames
}

///|
fn Channel::write(
  self : Channel,
  block : @pcm.StereoBlock,
) -> Unit raise ChannelError {
  let frames = self.frames_of(block)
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
) -> Unit raise ChannelError {
  let frames = self.frames_of(block)
  let result = tx_read_loopback(self.tx, block.interleaved_samples(), frames)
  check_read(result, requested_frames=frames)
}

///|
fn Channel::close(self : Channel) -> Unit {
  if !self.is_closed {
    self.is_closed = true
    tx_close(self.tx)
  }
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
  self.check_open()
  let out = self.counters
  tx_dma_counters(self.tx, out)
  { blocks_sent: out[0], underflows: out[1], }
}

///|
/// A running I2S TX output channel: DMA plays silence until the first write.
pub struct Output {
  config : OutputConfig
  priv channel : Channel
}

///|
/// Open and start an I2S output channel.
pub fn Output::open(config : OutputConfig) -> Output raise ChannelError {
  let channel = Channel::open(config, loopback=false)
  { config, channel, }
}

///|
/// Copy `block` into the DMA ring, waiting for a free buffer if the ring is
/// full. `block` must have `config.block_frames` frames, and can be refilled as soon as this returns: DMA never reads it.
pub fn Output::write(
  self : Output,
  block : @pcm.StereoBlock,
) -> Unit raise ChannelError {
  self.channel.write(block)
}

///|
pub fn Output::dma_counters(self : Output) -> DmaCounters {
  self.channel.dma_counters()
}

///|
/// Stop BCLK, WS and DMA and release the channel and its pins. The output cannot
/// be used afterwards, except to close it again, which does nothing.
pub fn Output::close(self : Output) -> Unit {
  self.channel.close()
}

///|
/// A running I2S TX channel paired with an internal RX path reading DOUT back
/// inside the chip, for hardware loopback verification.
pub struct Loopback {
  config : OutputConfig
  priv channel : Channel
}

///|
/// Open and start an I2S loopback channel.
pub fn Loopback::open(config : OutputConfig) -> Loopback raise ChannelError {
  let channel = Channel::open(config, loopback=true)
  { config, channel, }
}

///|
pub fn Loopback::write(
  self : Loopback,
  block : @pcm.StereoBlock,
) -> Unit raise ChannelError {
  self.channel.write(block)
}

///|
/// Fill the block with the next frames DOUT sent, waiting for them.
pub fn Loopback::read(
  self : Loopback,
  into~ : @pcm.StereoBlock,
) -> Unit raise ChannelError {
  self.channel.read_loopback(into)
}

///|
pub fn Loopback::dma_counters(self : Loopback) -> DmaCounters {
  self.channel.dma_counters()
}

///|
/// Like `Output::close`.
pub fn Loopback::close(self : Loopback) -> Unit {
  self.channel.close()
}

///|
/// Validated configuration of a 16-bit mono I2S input.
pub struct InputConfig {
  port : Int32
  sample_rate : Int32
  block_frames : Int32
  dma_blocks : Int32
  pins : InputPins
}

///|
/// The defaults suit speech from an INMP441 beside an `Output` on port 0:
/// 16 kHz in 20 ms DMA blocks. The DMA ring holds the latest `dma_blocks`
/// blocks; audio not read by then is lost, oldest first.
pub fn InputConfig::InputConfig(
  pins~ : InputPins,
  sample_rate~ : Int32 = 16000,
  block_frames~ : Int32 = 320,
  port~ : Int32 = 1,
  dma_blocks~ : Int32 = 4,
) -> InputConfig raise ConfigError {
  check_format(port, sample_rate, block_frames, dma_blocks)
  check_distinct(pins.bclk, pins.ws, pins.din)
  { port, sample_rate, block_frames, dma_blocks, pins, }
}

///|
pub impl Show for InputConfig with fn output(self, logger) {
  logger.write_string(
    "sample_rate=\{self.sample_rate} block_frames=\{self.block_frames} dma_blocks=\{self.dma_blocks}",
  )
}

///|
/// The C input channel (esp_idf.c), freed like `Tx`.
priv type Rx

///|
extern "c" fn rx_new() -> Rx = "moonbit_esp32s3_i2s_rx_new"

///|
#borrow(rx)
extern "c" fn rx_start(
  rx : Rx,
  port : Int32,
  sample_rate : Int32,
  block_frames : Int32,
  dma_blocks : Int32,
  bclk : Int32,
  ws : Int32,
  din : Int32,
) -> Int32 = "moonbit_esp32s3_i2s_rx_start"

///|
#borrow(rx, samples)
extern "c" fn rx_read(
  rx : Rx,
  samples : FixedArray[Int16],
  frames : Int32,
  timeout_ms : Int32,
) -> Int32 = "moonbit_esp32s3_i2s_rx_read"

///|
#borrow(rx)
extern "c" fn rx_close(rx : Rx) -> Unit = "moonbit_esp32s3_i2s_rx_close"

///|
/// A running mono I2S input. Each sample is the 16 most significant bits of
/// the left channel's 32-bit slot, which is where 24-bit microphones such as
/// the INMP441 (L/R pin to GND) put theirs.
pub struct Input {
  config : InputConfig
  priv rx : Rx
  priv mut is_closed : Bool
}

///|
/// Open and start an I2S input channel.
pub fn Input::open(config : InputConfig) -> Input raise ChannelError {
  let rx = rx_new()
  check(
    Open,
    rx_start(
      rx,
      config.port,
      config.sample_rate,
      config.block_frames,
      config.dma_blocks,
      config.pins.bclk,
      config.pins.ws,
      config.pins.din,
    ),
  )
  { config, rx, is_closed: false, }
}

///|
fn Input::check_open(self : Input) -> Unit {
  guard !self.is_closed else { abort("the I2S input is closed") }
}

///|
/// Fill the block with the next recorded frames, waiting for them. The block
/// can have any length.
pub fn Input::read(
  self : Input,
  into~ : @pcm.MonoBlock,
) -> Unit raise ChannelError {
  self.check_open()
  let frames = into.frame_count()
  // For every DMA block: twice the time it takes. Longer means that the clock has
  // stopped.
  let patience = @time.of_cycles(
      2 * self.config.block_frames,
      hz=self.config.sample_rate,
    ) +
    @time.ms(20)
  let result = rx_read(self.rx, into.samples(), frames, @esp.whole_ms(patience))
  check_read(result, requested_frames=frames)
}

///|
/// Forget what was recorded until now, so that the next `read` returns nothing
/// older. The DMA block being filled is forgotten too, and waited for: at most
/// one block.
pub fn Input::skip_to_now(self : Input) -> Unit raise ChannelError {
  self.check_open()
  let forgotten = @pcm.MonoBlock(frames=self.config.block_frames)
  let mut frames = forgotten.frame_count()
  while frames > 0 {
    frames = rx_read(self.rx, forgotten.samples(), forgotten.frame_count(), 0)
  }
  check(Read, -frames)
  self.read(into=forgotten)
}

///|
/// Like `Output::close`.
pub fn Input::close(self : Input) -> Unit {
  if !self.is_closed {
    self.is_closed = true
    rx_close(self.rx)
  }
}
