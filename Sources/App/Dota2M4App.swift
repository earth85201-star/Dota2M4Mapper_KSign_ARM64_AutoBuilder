// Dota2M4App.swift
// Crash-Safe Standalone Companion App for iPad Air 11" (M4) (2360x1640 px / 1180x820 pt)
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

final class CompanionRuntime: ObservableObject {
    let edgePan = EdgePanController()
    let keymap = KeymapEngine()
    let touchBridge = Dota2M4TouchBridge()
    private var bleRelay: BLETouchRelay?

    @Published var statusText = "พร้อมใช้งาน (กดปุ่มด้านล่างหากต้องการเชื่อมต่อ BLE Bridge)"
    @Published var mouseConnected = false
    @Published var kbConnected = false
    @Published var lastInputLog = "ยังไม่มีอินพุต — ลองต่อเมาส์หรือคีย์บอร์ด"
    @Published var engineStarted = false

    func startInputEngineIfNeeded() {
        guard !engineStarted else { return }
        engineStarted = true

        edgePan.touchBridge = touchBridge
        keymap.touchBridge = touchBridge
        keymap.virtualCursorProvider = { [weak self] in
            self?.edgePan.currentVirtualCursor ?? CGPoint(x: 590, y: 410)
        }

        mouseConnected = GCMouse.current != nil
        kbConnected = GCKeyboard.coalesced != nil

        edgePan.startListening()
        keymap.startKeyboardCapture()

        NotificationCenter.default.addObserver(
            forName: Notification.Name("Dota2M4TouchBegan"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let x = note.userInfo?["x"] as? CGFloat,
               let y = note.userInfo?["y"] as? CGFloat {
                self?.lastInputLog = "Touch -> \(Int(x))pt, \(Int(y))pt"
            }
        }
    }

    // Opt-in CoreBluetooth scan (never runs automatically on launch to avoid TCC crash)
    func startBleBridgeScan() {
        let relay = BLETouchRelay()
        relay.onStateChange = { [weak self] msg in
            DispatchQueue.main.async {
                self?.statusText = msg
            }
        }
        self.bleRelay = relay
        edgePan.touchBridge = relay
        keymap.touchBridge = relay
        relay.startScanning()
    }
}

final class PointerLockController: UIViewController {
    var lockEnabled: Bool = false {
        didSet {
            if isViewLoaded && view.window != nil {
                setNeedsUpdateOfPrefersPointerLocked()
            }
        }
    }

    override var prefersPointerLocked: Bool {
        return lockEnabled
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if lockEnabled {
            setNeedsUpdateOfPrefersPointerLocked()
        }
    }
}

struct PointerLockRepresentable: UIViewControllerRepresentable {
    var lockEnabled: Bool

    func makeUIViewController(context: Context) -> PointerLockController {
        let vc = PointerLockController()
        vc.view.backgroundColor = .clear
        vc.lockEnabled = lockEnabled
        return vc
    }

    func updateUIViewController(_ uiViewController: PointerLockController, context: Context) {
        uiViewController.lockEnabled = lockEnabled
    }
}

struct CompanionDashboardView: View {
    @StateObject private var runtime = CompanionRuntime()
    @State private var pointerLockEnabled = false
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
        ("1", "ไอเทมช่อง 1"),
        ("2", "ไอเทมช่อง 2"),
        ("3", "ไอเทมช่อง 3")
    ]

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(red: 0.043, green: 0.051, blue: 0.067).ignoresSafeArea()
            PointerLockRepresentable(lockEnabled: pointerLockEnabled)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dota2 M4 Companion")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                        Text("iPad Air 11\" (M4) · 2360×1640 px · Slide Over Ready")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color.white.opacity(0.6))
                    }

                    // Hardware & Live Input Status
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(runtime.mouseConnected ? "Mouse: เชื่อมต่อแล้ว" : "Mouse: รอเชื่อมต่อ")
                            Spacer()
                            Text(runtime.kbConnected ? "Keyboard: เชื่อมต่อแล้ว" : "Keyboard: รอเชื่อมต่อ")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.898, green: 0.325, blue: 0.271))

                        Text(runtime.lastInputLog)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)

                        Text(runtime.statusText)
                            .font(.system(size: 11))
                            .foregroundColor(Color.white.opacity(0.7))

                        HStack(spacing: 10) {
                            Button(pointerLockEnabled ? "ปิด Pointer Lock" : "เปิด Pointer Lock") {
                                pointerLockEnabled.toggle()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(pointerLockEnabled ? Color(red: 0.851, green: 0.267, blue: 0.212) : Color.white.opacity(0.12))
                            .foregroundColor(.white)
                            .cornerRadius(8)

                            Button("เชื่อมต่อ BLE Bridge") {
                                runtime.startBleBridgeScan()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.12))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                    }
                    .padding(14)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)

                    // Quick Roshan Timer (8-11 min)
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
                    .padding(14)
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
                    .padding(14)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)
                }
                .padding(16)
            }
        }
        .onAppear {
            runtime.startInputEngineIfNeeded()
        }
        .onReceive(timer) { _ in
            if timerActive { roshanSeconds += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidConnect)) { _ in
            runtime.mouseConnected = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidDisconnect)) { _ in
            runtime.mouseConnected = GCMouse.current != nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            runtime.kbConnected = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            runtime.kbConnected = GCKeyboard.coalesced != nil
        }
    }
}
