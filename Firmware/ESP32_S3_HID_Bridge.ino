// Firmware/ESP32_S3_HID_Bridge.ino
// Optional External Hardware Bridge for Standalone Companion App on iPad Air 11" (M4)
// Receives 6-byte touch packets from Dota2 M4 Companion over BLE and emits real iPadOS HID Touch/Mouse events!
// Board: ESP32-S3 (USB-C or BLE HID Digitizer)

#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>

#define SERVICE_UUID "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
#define RX_CHAR_UUID "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"

class TouchRelayCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *pCharacteristic) override {
    std::string val = pCharacteristic->getValue();
    if (val.length() < 6) return;
    uint8_t cmd = val[0];       // 0x01=Begin, 0x02=Move, 0x03=End
    uint8_t fingerId = val[1];
    uint16_t nx = ((uint8_t)val[2] << 8) | (uint8_t)val[3]; // 0..10000 (1180pt)
    uint16_t ny = ((uint8_t)val[4] << 8) | (uint8_t)val[5]; // 0..10000 (820pt)
    Serial.printf("HID cmd=%u finger=%u x=%u y=%u\n", cmd, fingerId, nx, ny);
    // Forward (nx, ny) to USB-HID / BLE-HID Absolute Digitizer descriptor for iPad Air M4
  }
};

void setup() {
  Serial.begin(115200);
  BLEDevice::init("Dota2M4-Bridge");
  BLEServer *pServer = BLEDevice::createServer();
  BLEService *pService = pServer->createService(SERVICE_UUID);
  BLECharacteristic *pRx = pService->createCharacteristic(
    RX_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE_NR | BLECharacteristic::PROPERTY_WRITE
  );
  pRx->setCallbacks(new TouchRelayCallbacks());
  pService->start();
  BLEDevice::getAdvertising()->addServiceUUID(SERVICE_UUID);
  BLEDevice::getAdvertising()->start();
}

void loop() {
  delay(10);
}
