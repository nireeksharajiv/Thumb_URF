#include "packet_assembly.h"

namespace tt {

Packet assemble_packet(const GloveSample& s, uint16_t seq,
                       const CalTable tables[3], const bool valid[3]) {
  Packet p = {};
  p.seq = seq;
  p.t_ms = s.t_ms;
  p.ip_raw = s.ip_raw;
  p.mcp_raw = s.mcp_raw;
  p.fsr_raw = s.fsr_raw;
  for (int a = 0; a < 3; ++a) {
    p.accel_mg[a] = s.accel_mg[a];
    p.gyro_ddps[a] = s.gyro_ddps[a];
  }

  uint8_t f = 0;
  if (s.imu_ok) f |= FLAG_IMU_OK;
  if (s.imu_ok && s.imu_saturated) f |= FLAG_IMU_SATURATED;
  if (s.ip_ok) f |= FLAG_IP_ADC_OK;
  if (s.mcp_ok) f |= FLAG_MCP_ADC_OK;
  if (s.fsr_ok) f |= FLAG_FSR_ADC_OK;

  if (valid[0] && valid[1]) {
    f |= FLAG_FLEX_CALIBRATED;
    if (f & FLAG_IP_ADC_OK) {
      p.ip_ddeg = cal_table_map(tables[0], s.ip_raw);
      if (p.ip_ddeg < -kDdegLimit || p.ip_ddeg > kDdegLimit) {
        f &= static_cast<uint8_t>(~FLAG_IP_ADC_OK);
      }
    }
    if (f & FLAG_MCP_ADC_OK) {
      p.mcp_ddeg = cal_table_map(tables[1], s.mcp_raw);
      if (p.mcp_ddeg < -kDdegLimit || p.mcp_ddeg > kDdegLimit) {
        f &= static_cast<uint8_t>(~FLAG_MCP_ADC_OK);
      }
    }
  }

  if (valid[2]) {
    f |= FLAG_FSR_CALIBRATED;
    if (f & FLAG_FSR_ADC_OK) {
      const int32_t mN = cal_table_map(tables[2], s.fsr_raw);
      if (mN > static_cast<int32_t>(kForceMnMax)) {
        f &= static_cast<uint8_t>(~FLAG_FSR_ADC_OK);
      } else {
        p.force_mN = mN < 0 ? 0 : static_cast<uint32_t>(mN);
      }
    }
  }

  p.flags = f;
  return p;
}

}  // namespace tt
