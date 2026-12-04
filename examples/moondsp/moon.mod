name = "dowdiness/moonbit-esp32s3-moondsp"

version = "0.1.0"

// moon.work resolves both from this checkout and ignores the versions:
// moonbit-esp32s3 is the parent directory and moondsp the pinned submodule
// third_party/moondsp. moondsp's own dependencies come from the registry.
import {
  "dowdiness/moonbit-esp32s3@0.1.0",
  "dowdiness/moondsp@0.6.0",
  "moonbitlang/quickcheck@0.15.1",
}

license = "Apache-2.0"

preferred_target = "native"

description = "moondsp sound on the XIAO ESP32-S3 through moonbit-esp32s3's I2S output."
