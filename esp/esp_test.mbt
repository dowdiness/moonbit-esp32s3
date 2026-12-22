///|
test "errors say what went wrong" {
  inspect(@esp.EspError(0x107), content="ESP_ERR_TIMEOUT")
  inspect(@esp.EspError(-1), content="ESP_FAIL")
  inspect(@esp.EspError(0x3001), content="esp_err_t 0x3001")
}

///|
test "negated errors and values" {
  assert_eq(@esp.check_value(7), 7)
  let raised = try @esp.check_value(-0x103) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  assert_eq(raised, Some(EspError(0x103)))
}

///|
test "waits are rounded up to whole milliseconds" {
  assert_eq(@esp.whole_ms(@time.zero), 0)
  assert_eq(@esp.whole_ms(@time.us(1)), 1)
  assert_eq(@esp.whole_ms(@time.ms(5)), 5)
  assert_eq(@esp.whole_ms(@time.ms(@int.MAX_VALUE)), @int.MAX_VALUE)
}
