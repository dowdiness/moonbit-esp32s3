// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "dowdiness/moonbit-esp32s3"

version = "0.1.0"

import {
  "moonbitlang/quickcheck@0.15.1",
}

readme = "README.mbt.md"

repository = "https://github.com/dowdiness/moonbit-esp32s3"

license = "Apache-2.0"

keywords = [ "esp32", "esp32-s3", "esp-idf", "embedded" ]

preferred_target = "native"

description = "MoonBit native backend on the Seeed Studio XIAO ESP32-S3 (ESP-IDF)."
