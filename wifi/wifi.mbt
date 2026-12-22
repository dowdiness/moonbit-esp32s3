// Wi-Fi station: the network under `live_api`. ESP-IDF's tasks keep the connection;
// MoonBit only waits for the first one.

///|
#borrow(ssid, password)
extern "c" fn ffi_connect(
  ssid : Bytes,
  ssid_len : Int32,
  password : Bytes,
  password_len : Int32,
  timeout_ms : Int32,
) -> Int32 = "moonbit_esp32s3_wifi_connect"

///|
/// Join a WPA2/WPA3 network, or an open one if `password` is empty, and wait
/// for an IP address, at most `within`. Once started, Wi-Fi reconnects by
/// itself, also after this raised a timeout. Call it once.
///
/// ESP-IDF keeps radio calibration data in the NVS partition. If that has no
/// free page (`esp_err_t` 0x110d) or a newer format (0x1110), this raises the
/// error: only the program or its user can know whether it may be erased.
pub fn connect(
  ssid~ : String,
  password~ : String,
  within~ : @time.Duration,
) -> Unit raise @esp.EspError {
  let ssid = @utf8.encode(ssid)
  let password = @utf8.encode(password)
  @esp.check(
    ffi_connect(
      ssid,
      ssid.length(),
      password,
      password.length(),
      @esp.whole_ms(within),
    ),
  )
}
