// Firmware/ESP32_S3_HID_Bridge.ino
// REAL USB-C HID Absolute Touchscreen Digitizer + BLE Bridge for iPad Air 11" (M4)
// Allows the STANDALONE Companion App to perform PC Edge-Panning & Hotkeys inside App Store Dota 2 Mobile!
//
// Arduino IDE Settings (ESP32 Arduino Core 3.x):
// - Board: "ESP32S3 Dev Module"
// - USB Mode: "USB-OTG (TinyUSB)"
// - Plug ESP32-S3 USB-C port into iPad Air M4 (or USB-C Hub alongside Mouse + Keyboard)
// - Open Dota2 M4 Companion App in Stage Manager / Slide Over -> Tap "เชื่อมต่อ BLE Bridge"

#include <Arduino.h>
#include "USB.h"
#include "USBHID.h"
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>

#define SERVICE_UUID "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
#define RX_CHAR_UUID "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"

static const uint8_t TOUCH_REPORT_ID = 0x01;

// Standard USB HID Absolute Single-Finger Digitizer Descriptor (0..10000 X/Y)
// Recognized natively by iPadOS without any jailbreak or app modification!
static const uint8_t hidTouchReportDescriptor[] = {
  0x05, 0x0D,        // Usage Page (Digitizer)
  0x09, 0x04,        // Usage (Touch Screen)
  0xA1, 0x01,        // Collection (Application)
  0x85, TOUCH_REPORT_ID, // Report ID (1)
  0x09, 0x22,        //   Usage (Finger)
  0xA1, 0x02,        //   Collection (Logical)
  0x09, 0x42,        //     Usage (Tip Switch)
  0x09, 0x32,        //     Usage (In Range)
  0x15, 0x00,        //     Logical Minimum (0)
  0x25, 0x01,        //     Logical Maximum (1)
  0x75, 0x01,        //     Report Size (1)
  0x95, 0x02,        //     Report Count (2)
  0x81, 0x02,        //     Input (Data, Var, Abs)
  0x75, 0x06,        //     Report Size (6) - padding
  0x95, 0x01,        //     Report Count (1)
  0x81, 0x03,        //     Input (Const)
  0x09, 0x51,        //     Usage (Contact Identifier)
  0x75, 0x08,        //     Report Size (8)
  0x95, 0x01,        //     Report Count (1)
  0x81, 0x02,        //     Input (Data, Var, Abs)
  0x05, 0x01,        //     Usage Page (Generic Desktop)
  0x09, 0x30,        //     Usage (X)
  0x09, 0x31,        //     Usage (Y)
  0x16, 0x00, 0x00,  //     Logical Minimum (0)
  0x26, 0x10, 0x27,  //     Logical Maximum (10000)
  0x75, 0x10,        //     Report Size (16)
  0x95, 0x02,        //     Report Count (2)
  0x81, 0x02,        //     Input (Data, Var, Abs)
  0xC0,              //   End Collection (Logical)
  0xC0               // End Collection (Application)
};

typedef struct __attribute__((packed)) {
  uint8_t flags;     // bit0=TipSwitch, bit1=InRange
  uint8_t contactId;
  uint16_t x;        // 0..10000
  uint16_t y;        // 0..10000
} TouchHidReport;

class IPadTouchDigitizer : public USBHIDDevice {
public:
  USBHID hid;
  uint16_t lastX = 5000;
  uint16_t lastY = 5000;

  IPadTouchDigitizer() {
    static bool initialized = false;
    if (!initialized) {
      initialized = true;
      hid.addDevice(this, sizeof(hidTouchReportDescriptor));
    }
  }

  void begin() {
    hid.begin();
  }

  uint16_t _onGetDescriptor(uint8_t *buffer) override {
    memcpy(buffer, hidTouchReportDescriptor, sizeof(hidTouchReportDescriptor));
    return sizeof(hidTouchReportDescriptor);
  }

  void sendTouch(uint8_t cmd, uint8_t fingerId, uint16_t nx, uint16_t ny) {
    TouchHidReport report;
    report.contactId = fingerId;
    if (cmd == 0x01 || cmd == 0x02) {
      lastX = nx > 10000 ? 10000 : nx;
      lastY = ny > 10000 ? 10000 : ny;
      report.flags = 0x03; // Tip Switch ON + In Range ON
      report.x = lastX;
      report.y = lastY;
    } else {
      report.flags = 0x00; // Finger lifted
      report.x = lastX;
      report.y = lastY;
    }
    hid.SendReport(TOUCH_REPORT_ID, &report, sizeof(report));
  }
};

IPadTouchDigitizer touchDigitizer;

class TouchRelayCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *pCharacteristic) override {
    String val = pCharacteristic->getValue();
    if (val.length() < 6) return;
    uint8_t cmd = (uint8_t)val[0];       // 0x01=Begin, 0x02=Move, 0x03=End
    uint8_t fingerId = (uint8_t)val[1];
    uint16_t nx = ((uint8_t)val[2] << 8) | (uint8_t)val[3]; // 0..10000 (1180pt)
    uint16_t ny = ((uint8_t)val[4] << 8) | (uint8_t)val[5]; // 0..10000 (820pt)
    touchDigitizer.sendTouch(cmd, fingerId, nx, ny);
  }
};

void setup() {
  touchDigitizer.begin();
  USB.begin();

  BLEDevice::init("Dota2M4-Bridge");
  BLEServer *pServer = BLEDevice::createServer();
  BLEService *pService = pServer->createService(SERVICE_UUID);
  BLECharacteristic *pRx = pService->createCharacteristic(
    RX_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE_NR | BLECharacteristic::PROPERTY_WRITE
  );
  pRx->setCallbacks(new TouchRelayCallbacks());
  pService->start();

  BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->addServiceUUID(SERVICE_UUID);
  pAdvertising->setScanResponse(true);
  BLEDevice::startAdvertising();
}

void loop() {
  delay(2);
}
