#include "calibration.h"

#include <Preferences.h>
#include <string.h>

#include "tt_protocol.h"

namespace calibration {

namespace {

const char* kNamespace = "ttcal";
const char* kKeys[CHANNEL_COUNT] = {"ip", "mcp", "fsr"};
const uint8_t kMagic = 0xC7;
const uint8_t kStoreVersion = 1;

struct Stored {
  uint8_t magic;
  uint8_t version;
  tt::CalTable table;
  uint16_t crc;
};

portMUX_TYPE g_mux = portMUX_INITIALIZER_UNLOCKED;
tt::CalTable g_active[CHANNEL_COUNT];
bool g_valid[CHANNEL_COUNT] = {false, false, false};
tt::CalTable g_pending[CHANNEL_COUNT];

uint16_t tableCrc(const tt::CalTable& t) {
  return tt::crc16_ccitt_false(reinterpret_cast<const uint8_t*>(&t), sizeof(t));
}

// Extra rule for the FSR: the lowest point must be the zero-load reference.
bool channelValid(Channel c, tt::CalTable& t, String& error) {
  if (!tt::cal_table_normalise(t)) {
    error = String(channelName(c)) +
            ": need 2-8 points with distinct values and raw counts that "
            "change in one direction only.";
    return false;
  }
  if (c == FSR && t.pts[0].value != 0) {
    error = "fsr: a zero-load point (0 mN) is required.";
    return false;
  }
  return true;
}

}  // namespace

const char* channelName(Channel c) { return kKeys[c]; }

void begin() {
  Preferences prefs;
  if (!prefs.begin(kNamespace, true)) return;  // nothing stored yet
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    Stored s;
    memset(&s, 0, sizeof(s));
    const size_t n = prefs.getBytes(kKeys[c], &s, sizeof(s));
    bool ok = n == sizeof(s) && s.magic == kMagic &&
              s.version == kStoreVersion && s.crc == tableCrc(s.table) &&
              tt::cal_table_valid(s.table);
    if (ok && c == FSR) ok = s.table.pts[0].value == 0;
    portENTER_CRITICAL(&g_mux);
    g_active[c] = s.table;
    g_valid[c] = ok;
    portEXIT_CRITICAL(&g_mux);
  }
  prefs.end();
}

void snapshot(tt::CalTable tables[CHANNEL_COUNT], bool valid[CHANNEL_COUNT]) {
  portENTER_CRITICAL(&g_mux);
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    tables[c] = g_active[c];
    valid[c] = g_valid[c];
  }
  portEXIT_CRITICAL(&g_mux);
}

bool addPendingPoint(Channel c, int32_t raw, int32_t value, String& error) {
  tt::CalTable& t = g_pending[c];
  if (t.count >= tt::kMaxCalPoints) {
    error = "too many points (max 8); use 'cal <ch> clear' to start again.";
    return false;
  }
  if (raw < 0 || raw > 4095) {
    error = "raw count out of range.";
    return false;
  }
  t.pts[t.count].raw = raw;
  t.pts[t.count].value = value;
  t.count++;
  return true;
}

void clearPending(Channel c) { memset(&g_pending[c], 0, sizeof(tt::CalTable)); }

bool savePending(String& error) {
  tt::CalTable checked[CHANNEL_COUNT];
  bool present[CHANNEL_COUNT];
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    present[c] = g_pending[c].count > 0;
    checked[c] = g_pending[c];
    if (present[c] && !channelValid(static_cast<Channel>(c), checked[c], error)) {
      return false;
    }
  }

  Preferences prefs;
  if (!prefs.begin(kNamespace, false)) {
    error = "could not open flash storage.";
    return false;
  }
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    if (!present[c]) continue;
    Stored s;
    memset(&s, 0, sizeof(s));
    s.magic = kMagic;
    s.version = kStoreVersion;
    s.table = checked[c];
    s.crc = tableCrc(s.table);
    if (prefs.putBytes(kKeys[c], &s, sizeof(s)) != sizeof(s)) {
      prefs.end();
      error = String("could not write ") + kKeys[c] + " to flash.";
      return false;
    }
  }
  prefs.end();

  portENTER_CRITICAL(&g_mux);
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    if (!present[c]) continue;
    g_active[c] = checked[c];
    g_valid[c] = true;
  }
  portEXIT_CRITICAL(&g_mux);
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    if (present[c]) clearPending(static_cast<Channel>(c));
  }
  return true;
}

void eraseAll() {
  Preferences prefs;
  if (prefs.begin(kNamespace, false)) {
    prefs.clear();
    prefs.end();
  }
  portENTER_CRITICAL(&g_mux);
  for (int c = 0; c < CHANNEL_COUNT; ++c) g_valid[c] = false;
  portEXIT_CRITICAL(&g_mux);
}

void print(Print& out) {
  tt::CalTable tables[CHANNEL_COUNT];
  bool valid[CHANNEL_COUNT];
  snapshot(tables, valid);
  for (int c = 0; c < CHANNEL_COUNT; ++c) {
    const bool fsr = c == FSR;
    out.printf("%s: %s\n", kKeys[c], valid[c] ? "CALIBRATED" : "not calibrated");
    if (valid[c]) {
      for (int i = 0; i < tables[c].count; ++i) {
        if (fsr) {
          out.printf("  raw %4ld -> %ld mN\n", (long)tables[c].pts[i].raw,
                     (long)tables[c].pts[i].value);
        } else {
          out.printf("  raw %4ld -> %.1f deg\n", (long)tables[c].pts[i].raw,
                     tables[c].pts[i].value / 10.0);
        }
      }
    }
    if (g_pending[c].count > 0) {
      out.printf("  (%d unsaved point(s) pending)\n", g_pending[c].count);
    }
  }
}

}  // namespace calibration
