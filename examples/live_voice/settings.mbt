// What `just menuconfig examples/live_voice` sets under "Live voice example".

///|
extern "c" fn ffi_wifi_ssid() -> Bytes = "live_voice_wifi_ssid"

///|
extern "c" fn ffi_wifi_password() -> Bytes = "live_voice_wifi_password"

///|
extern "c" fn ffi_uri() -> Bytes = "live_voice_uri"

///|
extern "c" fn ffi_model() -> Bytes = "live_voice_model"

///|
extern "c" fn ffi_instruction() -> Bytes = "live_voice_instruction"

///|
priv struct Settings {
  wifi_ssid : String
  wifi_password : String
  uri : String
  model : String
  instruction : String
}

///|
fn Settings::load() -> Settings {
  let settings = {
    wifi_ssid: @utf8.decode_lossy(ffi_wifi_ssid()),
    wifi_password: @utf8.decode_lossy(ffi_wifi_password()),
    uri: @utf8.decode_lossy(ffi_uri()),
    model: @utf8.decode_lossy(ffi_model()),
    instruction: @utf8.decode_lossy(ffi_instruction()),
  }
  guard settings.wifi_ssid != "" && settings.uri != "" else {
    abort(
      "set the Wi-Fi SSID and the WebSocket URI: just menuconfig examples/live_voice",
    )
  }
  settings
}
