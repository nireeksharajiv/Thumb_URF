#include "tt_protocol.h"

namespace tt {

uint16_t crc16_ccitt_false(const uint8_t* data, size_t len) {
  uint16_t crc = 0xFFFF;
  for (size_t i = 0; i < len; ++i) {
    crc ^= static_cast<uint16_t>(data[i]) << 8;
    for (int bit = 0; bit < 8; ++bit) {
      crc = (crc & 0x8000) ? static_cast<uint16_t>((crc << 1) ^ 0x1021)
                           : static_cast<uint16_t>(crc << 1);
    }
  }
  return crc;
}

namespace {

// Bounded text writer: never writes past cap - 1 (room for NUL).
struct Writer {
  char* buf;
  size_t cap;
  size_t len;
  bool ok;

  void ch(char c) {
    if (len + 1 < cap) {
      buf[len++] = c;
    } else {
      ok = false;
    }
  }
  void str(const char* s) {
    while (*s) ch(*s++);
  }
  void u(uint32_t v) {
    char tmp[10];
    int n = 0;
    do {
      tmp[n++] = static_cast<char>('0' + (v % 10));
      v /= 10;
    } while (v != 0);
    while (n > 0) ch(tmp[--n]);
  }
  void i(int32_t v) {
    if (v < 0) {
      ch('-');
      u(static_cast<uint32_t>(-static_cast<int64_t>(v)));
    } else {
      u(static_cast<uint32_t>(v));
    }
  }
  void hex(uint32_t v, int digits) {
    static const char kHex[] = "0123456789ABCDEF";
    for (int d = digits - 1; d >= 0; --d) ch(kHex[(v >> (4 * d)) & 0xF]);
  }
};

bool ddeg_in_bounds(int32_t v) { return v >= -kDdegLimit && v <= kDdegLimit; }

}  // namespace

size_t build_line(const Packet& p, char* out, size_t out_cap) {
  if (out == nullptr || out_cap == 0) return 0;
  out[0] = '\0';

  const uint8_t f = p.flags;
  if (f & FLAG_RESERVED_MASK) return 0;

  const bool imu = f & FLAG_IMU_OK;
  const bool ip = f & FLAG_IP_ADC_OK;
  const bool mcp = f & FLAG_MCP_ADC_OK;
  const bool fsr = f & FLAG_FSR_ADC_OK;
  const bool ip_cal = (f & FLAG_FLEX_CALIBRATED) && ip;
  const bool mcp_cal = (f & FLAG_FLEX_CALIBRATED) && mcp;
  const bool force_cal = (f & FLAG_FSR_CALIBRATED) && fsr;

  if (ip && p.ip_raw > kRawMax) return 0;
  if (mcp && p.mcp_raw > kRawMax) return 0;
  if (fsr && p.fsr_raw > kRawMax) return 0;
  if (ip_cal && !ddeg_in_bounds(p.ip_ddeg)) return 0;
  if (mcp_cal && !ddeg_in_bounds(p.mcp_ddeg)) return 0;
  if (force_cal && p.force_mN > kForceMnMax) return 0;

  Writer w = {out, out_cap < kMaxLineBytes + 1 ? out_cap : kMaxLineBytes + 1,
              0, true};
  w.str("TT1");
  w.ch(',');
  w.u(p.seq);
  w.ch(',');
  w.u(p.t_ms);
  w.ch(',');
  if (ip) w.u(p.ip_raw);
  w.ch(',');
  if (mcp) w.u(p.mcp_raw);
  w.ch(',');
  if (fsr) w.u(p.fsr_raw);
  w.ch(',');
  if (ip_cal) w.i(p.ip_ddeg);
  w.ch(',');
  if (mcp_cal) w.i(p.mcp_ddeg);
  w.ch(',');
  if (force_cal) w.u(p.force_mN);
  for (int a = 0; a < 3; ++a) {
    w.ch(',');
    if (imu) w.i(p.accel_mg[a]);
  }
  for (int a = 0; a < 3; ++a) {
    w.ch(',');
    if (imu) w.i(p.gyro_ddps[a]);
  }
  w.ch(',');
  w.hex(f, 2);

  const uint16_t crc =
      crc16_ccitt_false(reinterpret_cast<const uint8_t*>(out), w.len);
  w.ch('*');
  w.hex(crc, 4);
  w.ch('\n');

  if (!w.ok) {
    out[0] = '\0';
    return 0;
  }
  out[w.len] = '\0';
  return w.len;
}

}  // namespace tt
