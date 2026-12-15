// Dota2M4App.swift
// Standalone Companion App for iPad Air 11" (M4) (2360x1640 px / 1180x820 pt)
// Supports Slide Over / Stage Manager alongside Dota 2 Mobile + KSign Safe Installation

import SwiftUI
import UIKit
import Combine
import GameController

@main
struct Dota2M4App: App {
    var body: some Scene {
        WindowGroup {
            CompanionDashboardView()
                .preferredColorScheme(.dark)
        }
    }
}

final class PointerLockViewController: UIViewController {
    let edgePan = EdgePanController()
    let keymap = KeymapEngine()
    let bleRelay = BLETouchRelay()
    var onStatusUpdate: ((String) -> Void)?

    override var prefersPointerLocked: Bool {
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        edgePan.touchBridge = bleRelay
        keymap.touchBridge = bleRelay
        keymap.virtualCursorProvider = { [weak self] in
            self?.edgePan.currentVirtualCursor ?? CGPoint(x: 590, y: 410)
        }
        bleRelay.onStateChange = { [weak self] msg in
            self?.onStatusUpdate?(msg)
        }
        bleRelay.startScanning()
        edgePan.startListening()
        keymap.startKeyboardCapture()
        setNeedsUpdateOfPrefersPointerLocked()
    }
}

struct CompanionEngineHost: UIViewControllerRepresentable {
    @Binding var bleStatus: String

    func makeUIViewController(context: Context) -> PointerLockViewController {
        let vc = PointerLockViewController()
        vc.onStatusUpdate = { text in
            DispatchQueue.main.async {
                bleStatus = text
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: PointerLockViewController, context: Context) {}
}

struct CompanionDashboardView: View {
    @State private var bleStatus = "กำลังค้นหา BLE HID Bridge (ESP32-S3)..."
    @State private var mouseConnected = GCMouse.current != nil
    @State private var kbConnected = GCKeyboard.coalesced != nil
    @State private var roshanSeconds = 0
    @State private var timerActive = false

    private let hotkeys: [(String, String)] = [
        ("RMB / WASD", "เดิน / Right-Click Move"),
        ("Q", "สกิล 1 (Shrapnel)"),
        ("W", "สกิล 2 (Take Aim)"),
        ("R", "อัลติเมท (Assassinate)"),
        ("Ctrl+Q", "อัปเลเวลสกิล 1 (+)"),
        ("Ctrl+W", "อัปเลเวลสกิล 2 (+)"),
        ("A", "โจมตีปกติ (Attack)"),
        ("C", "ลาสครีป (Last Hit)"),
        ("S", "หยุดแอนิเมชัน (Stop)"),
        ("Space", "ล็อกเป้าฮีโร่ (Heroes)"),
        ("T", "วาร์ป TP Scroll"),
        ("1", "ไอเทมช่อง 1")
    ]

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(red: 0.043, green: 0.051, blue: 0.067).ignoresSafeArea()
            CompanionEngineHost(bleStatus: $bleStatus)
                .frame(width: 1, height: 1)
                .opacity(0.01)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dota2 M4 Companion")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                        Text("iPad Air 11\" (M4) · 1180×820 pt · Slide Over Ready")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color.white.opacity(0.6))
                    }

                    // Hardware & BLE Status
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(mouseConnected ? "Mouse: เชื่อมต่อแล้ว" : "Mouse: รอเชื่อมต่อ")
                            Spacer()
                            Text(kbConnected ? "Keyboard: เชื่อมต่อแล้ว" : "Keyboard: รอเชื่อมต่อ")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(red: 0.898, green: 0.325, blue: 0.271))

                        Text(bleStatus)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color.white.opacity(0.75))
                    }
                    .padding(12)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)

                    // Quick Roshan Timer (8-11 min) for Slide Over companion use
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Roshan Timer (8:00 - 11:00)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                            Text(String(format: "%02d:%02d", roshanSeconds / 60, roshanSeconds % 60))
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundColor(roshanSeconds >= 480 ? .orange : .white)
                        }
                        Spacer()
                        Button(timerActive ? "รีเซ็ต" : "เริ่มจับเวลา") {
                            if timerActive {
                                timerActive = false
                                roshanSeconds = 0
                            } else {
                                roshanSeconds = 0
                                timerActive = true
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.851, green: 0.267, blue: 0.212))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    .padding(12)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)

                    // Active Hotkeys Cheat-Sheet
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ปุ่มคีย์ลัดที่ตั้งไว้ (24 ปุ่ม)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)

                        ForEach(Array(hotkeys.enumerated()), id: \.offset) { _, pair in
                            HStack {
                                Text(pair.1)
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.white.opacity(0.85))
                                Spacer()
                                Text(pair.0)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.1))
                                    .foregroundColor(.white)
                                    .cornerRadius(5)
                            }
                            Divider().background(Color.white.opacity(0.08))
                        }
                    }
                    .padding(12)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)
                }
                .padding(16)
            }
        }
        .onReceive(timer) { _ in
            if timerActive { roshanSeconds += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidConnect)) { _ in
            mouseConnected = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            kbConnected = true
        }
    }
}
