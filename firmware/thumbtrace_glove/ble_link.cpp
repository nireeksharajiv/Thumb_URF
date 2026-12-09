#include "ble_link.h"

#include <Arduino.h>
#include <BLE2902.h>
#include <BLEDevice.h>
#include <BLEServer.h>

#include "calibration.h"
#include "config.h"
#include "packet_assembly.h"
#include "sampler.h"
#include "tt_protocol.h"

namespace ble_link {

namespace {

BLEServer* g_server = nullptr;
BLECharacteristic* g_char = nullptr;
BLE2902* g_cccd = nullptr;

volatile bool g_connected = false;
volatile uint16_t g_connId = 0;
volatile bool g_mirror = false;
volatile uint32_t g_sent = 0;
volatile uint32_t g_buildErrors = 0;

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer*, esp_ble_gatts_cb_param_t* param) override {
    g_connId = param->connect.conn_id;
    g_connected = true;
  }
  void onDisconnect(BLEServer*) override {
    g_connected = false;
    // Advertise again so the app can reconnect.
    BLEDevice::startAdvertising();
  }
};

uint16_t peerMtu() {
  if (!g_connected || g_server == nullptr) return 23;
  const uint16_t mtu = g_server->getPeerMTU(g_connId);
  return mtu < 23 ? 23 : mtu;
}

// Sends one line, split into notifications of at most (MTU - 3) bytes.
void sendLine(const char* line, size_t len) {
  const size_t chunk = peerMtu() - 3;
  for (size_t off = 0; off < len; off += chunk) {
    const size_t n = (len - off) < chunk ? (len - off) : chunk;
    g_char->setValue(reinterpret_cast<uint8_t*>(const_cast<char*>(line + off)), n);
    g_char->notify();
  }
}

void transmitTask(void*) {
  const TickType_t period = pdMS_TO_TICKS(1000 / TT_TRANSMIT_RATE_HZ);
  TickType_t lastWake = xTaskGetTickCount();
  uint16_t seq = 0;
  uint32_t lastSampleId = 0;
  char line[tt::kMaxLineBytes + 1];

  for (;;) {
    vTaskDelayUntil(&lastWake, period);
    if (!g_connected || g_cccd == nullptr || !g_cccd->getNotifications()) {
      continue;
    }

    const GloveSample s = sampler::latest();
    // Never send the same sample twice (spec section 5).
    if (s.id == 0 || s.id == lastSampleId) continue;
    lastSampleId = s.id;

    tt::CalTable tables[calibration::CHANNEL_COUNT];
    bool valid[calibration::CHANNEL_COUNT];
    calibration::snapshot(tables, valid);

    const tt::Packet packet = tt::assemble_packet(s, seq, tables, valid);
    const size_t len = tt::build_line(packet, line, sizeof(line));
    if (len == 0) {
      g_buildErrors++;
      continue;  // seq is only consumed by packets actually sent
    }

    sendLine(line, len);
    seq++;  // wraps 65535 -> 0
    g_sent++;
    if (g_mirror) Serial.print(line);
  }
}

}  // namespace

void begin() {
  BLEDevice::init(TT_DEVICE_NAME);
  BLEDevice::setMTU(247);  // local maximum; the peer negotiates the final MTU

  g_server = BLEDevice::createServer();
  g_server->setCallbacks(new ServerCallbacks());

  BLEService* service = g_server->createService(TT_SERVICE_UUID);
  g_char = service->createCharacteristic(TT_CHARACTERISTIC_UUID,
                                         BLECharacteristic::PROPERTY_NOTIFY);
  g_cccd = new BLE2902();
  g_char->addDescriptor(g_cccd);
  service->start();

  BLEAdvertising* adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(TT_SERVICE_UUID);
  adv->setScanResponse(true);  // carries the device name
  BLEDevice::startAdvertising();

  xTaskCreate(transmitTask, "tt_ble_tx", 4096, nullptr, 2, nullptr);
}

bool isConnected() { return g_connected; }
bool notificationsEnabled() {
  return g_connected && g_cccd != nullptr && g_cccd->getNotifications();
}
uint32_t packetsSent() { return g_sent; }
uint32_t buildErrors() { return g_buildErrors; }
uint16_t currentMtu() { return peerMtu(); }
void setMirrorToSerial(bool enabled) { g_mirror = enabled; }

}  // namespace ble_link
