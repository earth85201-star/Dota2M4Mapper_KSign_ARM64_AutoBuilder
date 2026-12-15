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

    public func startScanning() {
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            onStateChange?("Bluetooth พร้อมใช้งาน · กำลังสแกนหา BLE HID Bridge...")
            central.scanForPeripherals(withServices: [serviceUUID], options: nil)
        } else {
            onStateChange?("โหมด Slide Over Companion (เปิด Bluetooth เพื่อเชื่อมต่อ HID Bridge)")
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

    @objc public func beginTouch(fingerId: Int, at point: CGPoint) {
        sendPacket(cmd: 0x01, fingerId: fingerId, xPt: point.x, yPt: point.y)
    }

    @objc public func moveTouch(fingerId: Int, to point: CGPoint) {
        sendPacket(cmd: 0x02, fingerId: fingerId, xPt: point.x, yPt: point.y)
    }

    @objc public func endTouch(fingerId: Int) {
        sendPacket(cmd: 0x03, fingerId: fingerId, xPt: 0, yPt: 0)
    }

    @objc public func tap(fingerId: Int, at point: CGPoint, durationMs: Int) {
        beginTouch(fingerId: fingerId, at: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(durationMs)) { [weak self] in
            self?.endTouch(fingerId: fingerId)
        }
    }

    @objc public func quickcastDrag(fingerId: Int, from start: CGPoint, to end: CGPoint) {
        beginTouch(fingerId: fingerId, at: start)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
            self?.moveTouch(fingerId: fingerId, to: end)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24)) { [weak self] in
                self?.endTouch(fingerId: fingerId)
            }
        }
    }
}
