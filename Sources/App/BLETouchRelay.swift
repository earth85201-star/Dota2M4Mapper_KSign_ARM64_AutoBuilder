// BLETouchRelay.swift
// CoreBluetooth Touch Relay for Standalone Companion App (No Game IPA Modification Needed)
// Sends 1180x820 pt touch & edge-pan packets to an external ESP32-S3 / Pico W BLE HID Bridge

import Foundation
import CoreBluetooth
import CoreGraphics

public final class BLETouchRelay: NSObject, TouchSynthesizerBridge, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    private let txCharUUID  = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")

    private var central: CBCentralManager?
    private var bridgePeripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    public var onStateChange: ((String) -> Void)?

    @discardableResult
    public func startScanning() -> Bool {
        guard let desc = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String,
              !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onStateChange?("ไม่สามารถเปิด BLE ได้: Info.plist ไม่มีสิทธิ์ Bluetooth (ให้ใช้ไฟล์ project.yml + Info.plist เวอร์ชันล่าสุดแล้ว Build ใหม่)")
            return false
        }

        if let existing = central {
            if existing.state == .poweredOn {
                onStateChange?("กำลังสแกนหา ESP32-S3 BLE Bridge...")
                existing.scanForPeripherals(withServices: [serviceUUID], options: nil)
            } else {
                onStateChange?("Bluetooth ยังไม่พร้อม (สถานะ: \(existing.state.rawValue)) — กรุณาเปิด Bluetooth ใน Settings")
            }
            return true
        }

        onStateChange?("กำลังเริ่มต้น Bluetooth เพื่อค้นหา ESP32-S3 BLE Bridge...")
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        return true
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            onStateChange?("Bluetooth พร้อมใช้งาน · กำลังสแกนหา ESP32-S3 BLE Bridge...")
            central.scanForPeripherals(withServices: [serviceUUID], options: nil)
        case .unauthorized:
            onStateChange?("ยังไม่ได้อนุญาต Bluetooth — เปิด Settings > Dota2M4Mapper > Bluetooth")
        case .poweredOff:
            onStateChange?("กรุณาเปิด Bluetooth บน iPad ก่อนกดเชื่อมต่อ BLE Bridge")
        case .unsupported:
            onStateChange?("อุปกรณ์นี้ไม่รองรับ Bluetooth LE")
        default:
            onStateChange?("โหมด Slide Over Companion (กำลังรอสถานะ Bluetooth...)")
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        bridgePeripheral = peripheral
        bridgePeripheral?.delegate = self
        central.stopScan()
        central.connect(peripheral, options: nil)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        onStateChange?("เชื่อมต่อ BLE HID Bridge แล้ว: \(peripheral.name ?? "Dota2M4-Bridge")")
        peripheral.discoverServices([serviceUUID])
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            peripheral.discoverCharacteristics([txCharUUID], for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        writeChar = chars.first(where: { $0.uuid == txCharUUID })
    }

    private func sendPacket(cmd: UInt8, fingerId: Int, xPt: CGFloat, yPt: CGFloat) {
        guard let peripheral = bridgePeripheral, let char = writeChar else { return }
        let nx = UInt16(max(0, min(10000, Int((xPt / 1180.0) * 10000.0))))
        let ny = UInt16(max(0, min(10000, Int((yPt / 820.0) * 10000.0))))
        let bytes: [UInt8] = [
            cmd,
            UInt8(fingerId & 0xFF),
            UInt8((nx >> 8) & 0xFF), UInt8(nx & 0xFF),
            UInt8((ny >> 8) & 0xFF), UInt8(ny & 0xFF)
        ]
        peripheral.writeValue(Data(bytes), for: char, type: .withoutResponse)
    }

    @objc(beginTouch:x:y:) public func beginTouch(fingerId: Int, x: Double, y: Double) {
        sendPacket(cmd: 0x01, fingerId: fingerId, xPt: CGFloat(x), yPt: CGFloat(y))
    }

    @objc(moveTouch:x:y:) public func moveTouch(fingerId: Int, x: Double, y: Double) {
        sendPacket(cmd: 0x02, fingerId: fingerId, xPt: CGFloat(x), yPt: CGFloat(y))
    }

    @objc(endTouch:) public func endTouch(fingerId: Int) {
        sendPacket(cmd: 0x03, fingerId: fingerId, xPt: 0, yPt: 0)
    }

    @objc(cancelTouch:) public func cancelTouch(fingerId: Int) {
        endTouch(fingerId: fingerId)
    }

    @objc(tapTouch:x:y:durationMs:) public func tap(fingerId: Int, x: Double, y: Double, durationMs: Int) {
        beginTouch(fingerId: fingerId, x: x, y: y)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(durationMs)) { [weak self] in
            self?.endTouch(fingerId: fingerId)
        }
    }

    @objc(quickcastTouch:fromX:fromY:toX:toY:) public func quickcastDrag(fingerId: Int, fromX: Double, fromY: Double, toX: Double, toY: Double) {
        beginTouch(fingerId: fingerId, x: fromX, y: fromY)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
            self?.moveTouch(fingerId: fingerId, x: toX, y: toY)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24)) { [weak self] in
                self?.endTouch(fingerId: fingerId)
            }
        }
    }
}
