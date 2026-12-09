// BLE communication: GATT server with the app's existing service and
// notify characteristic, and a TT_TRANSMIT_RATE_HZ transmit task.
//
// The transmit task only reads the sampler's latest sample; it never reads
// sensors itself, so BLE timing cannot disturb the sampling schedule.
#pragma once

#include <stdint.h>

namespace ble_link {

void begin();

bool isConnected();
bool notificationsEnabled();
uint32_t packetsSent();
uint32_t buildErrors();
uint16_t currentMtu();

// When true, every transmitted line is also printed to Serial.
void setMirrorToSerial(bool enabled);

}  // namespace ble_link
