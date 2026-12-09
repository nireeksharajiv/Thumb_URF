#include "calibration_table.h"

namespace tt {

bool cal_table_valid(const CalTable& t) {
  if (t.count < 2 || t.count > kMaxCalPoints) return false;
  for (int i = 0; i < t.count; ++i) {
    if (t.pts[i].raw < 0 || t.pts[i].raw > 4095) return false;
  }
  const bool increasing = t.pts[1].raw > t.pts[0].raw;
  for (int i = 1; i < t.count; ++i) {
    if (t.pts[i].value <= t.pts[i - 1].value) return false;
    if (increasing ? t.pts[i].raw <= t.pts[i - 1].raw
                   : t.pts[i].raw >= t.pts[i - 1].raw) {
      return false;
    }
  }
  return true;
}

bool cal_table_normalise(CalTable& t) {
  if (t.count < 2 || t.count > kMaxCalPoints) return false;
  // Insertion sort by value (at most 8 points).
  for (int i = 1; i < t.count; ++i) {
    CalPoint key = t.pts[i];
    int j = i - 1;
    while (j >= 0 && t.pts[j].value > key.value) {
      t.pts[j + 1] = t.pts[j];
      --j;
    }
    t.pts[j + 1] = key;
  }
  return cal_table_valid(t);
}

namespace {

int32_t interpolate(const CalPoint& a, const CalPoint& b, int32_t raw) {
  int64_t num = static_cast<int64_t>(raw - a.raw) * (b.value - a.value);
  int64_t den = static_cast<int64_t>(b.raw) - a.raw;
  if (den < 0) {
    num = -num;
    den = -den;
  }
  // Round half away from zero.
  const int64_t q = (num >= 0 ? num + den / 2 : num - den / 2) / den;
  return static_cast<int32_t>(a.value + q);
}

}  // namespace

int32_t cal_table_map(const CalTable& t, int32_t raw) {
  const bool increasing = t.pts[1].raw > t.pts[0].raw;
  // Raw counts are monotonic, so the first segment whose far end is at or
  // beyond [raw] contains it; values before the first point use segment 0
  // and values after the last point use the last segment.
  int seg = t.count - 2;
  for (int i = 0; i < t.count - 1; ++i) {
    const bool within = increasing ? raw <= t.pts[i + 1].raw
                                   : raw >= t.pts[i + 1].raw;
    if (within) {
      seg = i;
      break;
    }
  }
  return interpolate(t.pts[seg], t.pts[seg + 1], raw);
}

}  // namespace tt
