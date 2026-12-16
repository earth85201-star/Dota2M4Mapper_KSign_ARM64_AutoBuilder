// Dota2M4App.swift
// Crash-Safe Standalone Companion App for iPad Air 11" (M4) (2360x1640 px / 1180x820 pt)
// Includes:
// 1) Pixel-Exact Fullscreen 1:1 Calibration Crosshairs for iPadOS Switch Control / AssistiveTouch
// 2) Live PC-Grade Mouse Edge-Panning & Keyboard Touch Visualizer
// 3) Crash-Safe BLE HID Bridge Relay (ESP32-S3) for Full PC Controls without Game Mod

import SwiftUI
import UIKit
import Combine
import GameController

struct CalibrationPoint: Identifiable {
    let id: String
    let key: String
    let label: String
    let xPct: CGFloat
    let yPct: CGFloat
    let radiusPt: CGFloat
}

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

    @Published var statusText = "พร้อมใช้งาน · เชื่อมต่อ ESP32-S3 BLE Bridge เพื่อเลื่อนขอบจอข้ามไปคุมเกม"
    @Published var mouseConnected = false
    @Published var kbConnected = false
    @Published var lastInputLog = "ยังไม่มีอินพุต — ลองเลื่อนเมาส์ชนขอบจอหรือกดคีย์บอร์ด Q/W/R"
    @Published var panDirectionText = "Edge Pan: พร้อมทำงาน (เลื่อนเมาส์แตะขอบจอเพื่อทดสอบ)"
    @Published var lastTouchPoint: CGPoint? = nil
    @Published var engineStarted = false

    func startInputEngineIfNeeded() {
        guard !engineStarted else { return }
        engineStarted = true

        touchBridge.enableUIKitInjection = false
        edgePan.showFloatingToggle = false
        edgePan.useFullScreenOutputCoords = true
        keymap.useFullScreenOutputCoords = true
        edgePan.touchBridge = touchBridge
        keymap.touchBridge = touchBridge
        keymap.virtualCursorProvider = { [weak self] in
            self?.edgePan.currentVirtualCursor ?? CGPoint(x: 590, y: 410)
        }
        keymap.isEnabledProvider = { [weak self] in
            self?.edgePan.isEnabled ?? true
        }
        edgePan.onMouseAuxButton = { [weak self] hid, pressed in
            self?.keymap.dispatch(hidUsage: hid, pressed: pressed)
        }
        edgePan.onPanDirectionChanged = { [weak self] dirText in
            DispatchQueue.main.async {
                self?.panDirectionText = dirText
            }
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
                self?.lastTouchPoint = CGPoint(x: x, y: y)
                self?.lastInputLog = "Touch -> \(Int(x))pt, \(Int(y))pt"
            }
        }
    }

    // Opt-in CoreBluetooth scan (guards Info.plist key before touching CoreBluetooth to prevent iOS TCC crash)
    func startBleBridgeScan() {
        let relay = self.bleRelay ?? BLETouchRelay()
        relay.onStateChange = { [weak self] msg in
            DispatchQueue.main.async {
                self?.statusText = msg
            }
        }
        self.bleRelay = relay
        if relay.startScanning() {
            edgePan.touchBridge = relay
            keymap.touchBridge = relay
        }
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

struct FullscreenCalibrationView: View {
    @ObservedObject var runtime: CompanionRuntime
    let points: [CalibrationPoint]
    let onClose: () -> Void
    @State private var showSwitchGuide = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.03, green: 0.04, blue: 0.06)

                // Edge Panning Zone Visual Frame
                Rectangle()
                    .strokeBorder(Color(red: 0.898, green: 0.325, blue: 0.271).opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(34)

                // All 1:1 calibrated target points centered with 0px safe-area/label drift
                ForEach(points) { pt in
                    let px = geo.size.width * pt.xPct
                    let py = geo.size.height * pt.yPct
                    let diameter = max(28, min(140, pt.radiusPt * 2))
                    ZStack {
                        Circle()
                            .stroke(Color(red: 0.898, green: 0.325, blue: 0.271), lineWidth: 2)
                            .frame(width: diameter, height: diameter)
                            .background(Circle().fill(Color(red: 0.898, green: 0.325, blue: 0.271).opacity(0.18)))
                        Circle()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 4, height: 4)
                        Text(pt.key)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.85))
                            .cornerRadius(4)
                            .offset(y: -(diameter * 0.5) - 10)
                    }
                    .frame(width: diameter, height: diameter)
                    .position(x: px, y: py)
                }

                // Live pulse dot when physical keyboard or mouse edge-pan triggers
                if let livePt = runtime.lastTouchPoint {
                    Circle()
                        .fill(Color.green.opacity(0.55))
                        .frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Color.green, lineWidth: 2))
                        .position(x: livePt.x, y: livePt.y)
                        .allowsHitTesting(false)
                }

                // Top Control Strip
                VStack {
                    HStack(spacing: 10) {
                        Text("โหมดทาบจุด 1:1 (iPad Air M4) · \(runtime.lastInputLog)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Button(showSwitchGuide ? "ซ่อนวิธีตั้ง Switch Control" : "วิธีผูกปุ่ม iPadOS (ฟรี)") {
                            showSwitchGuide.toggle()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.16))
                        .foregroundColor(.white)
                        .cornerRadius(6)

                        Button("ปิดหน้านี้") {
                            onClose()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(red: 0.851, green: 0.267, blue: 0.212))
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.82))
                    .cornerRadius(10)
                    .padding(.top, 14)

                    if showSwitchGuide {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("วิธีประยุกต์ให้กดคีย์บอร์ดลงจุดสกิลใน Dota 2 โดยใช้แอปแยก (ไม่แก้ไฟล์เกม):")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                            Text("1. เปิด Settings > การช่วยการเข้าถึง > การควบคุมสวิตช์ (Switch Control) > สวิตช์ > เพิ่มสวิตช์คีย์บอร์ดภายนอก (เช่น Q, W, R)")
                            Text("2. เข้าเมนู สูตรคำสั่ง (Recipes) > สร้างสูตรใหม่ > ผูกสวิตช์กับ 'คำสั่งนิ้วกำหนดเอง' แล้วแตะลงตำแหน่งวงกลมสีแดงบนหน้าจอนี้ให้ตรงจุด")
                            Text("3. สำหรับเมาส์เลื่อนขอบจอ Edge Panning ข้ามไปเกมจริง ต้องใช้ผ่านบอร์ด ESP32-S3 (ปุ่ม BLE Bridge) หรือฉีด .dylib เข้า .ipa เกมใน KSign")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(Color.white.opacity(0.9))
                        .padding(12)
                        .frame(maxWidth: 680, alignment: .leading)
                        .background(Color.black.opacity(0.88))
                        .cornerRadius(10)
                        .padding(.top, 6)
                    }

                    Spacer()
                }
            }
        }
        .ignoresSafeArea()
    }
}

struct CompanionDashboardView: View {
    @StateObject private var runtime = CompanionRuntime()
    @State private var pointerLockEnabled = false
    @State private var showCalibrationOverlay = false
    @State private var roshanSeconds = 0
    @State private var timerActive = false
    @State private var isTotpUnlocked = TOTPAuthManager.shared.isUnlocked
    @State private var totpInput = ""
    @State private var totpFeedback = ""

    private let calibrationPoints: [CalibrationPoint] = [
        CalibrationPoint(id: "joy-move", key: "RMB / WASD", label: "เดิน / Right-Click Move", xPct: 0.1300, yPct: 0.8320, radiusPt: 76),
        CalibrationPoint(id: "skill-q", key: "Q", label: "สกิล 1 (Skill 1)", xPct: 0.7820, yPct: 0.8060, radiusPt: 30),
        CalibrationPoint(id: "skill-w", key: "W", label: "สกิล 2 (Skill 2)", xPct: 0.8070, yPct: 0.7310, radiusPt: 30),
        CalibrationPoint(id: "skill-e", key: "E", label: "สกิล 3 (Skill 3)", xPct: 0.8580, yPct: 0.6810, radiusPt: 30),
        CalibrationPoint(id: "skill-r", key: "R", label: "อัลติเมท (Ultimate)", xPct: 0.9190, yPct: 0.6780, radiusPt: 32),
        CalibrationPoint(id: "lvl-q", key: "Ctrl+Q", label: "อัปเลเวลสกิล 1 (+)", xPct: 0.8110, yPct: 0.8070, radiusPt: 16),
        CalibrationPoint(id: "lvl-w", key: "Ctrl+W", label: "อัปเลเวลสกิล 2 (+)", xPct: 0.8420, yPct: 0.7360, radiusPt: 16),
        CalibrationPoint(id: "combat-attack", key: "A", label: "โจมตีปกติ (Attack)", xPct: 0.8930, yPct: 0.8340, radiusPt: 50),
        CalibrationPoint(id: "combat-lasthit", key: "C", label: "ลาสครีป (Last Hit)", xPct: 0.7060, yPct: 0.7550, radiusPt: 24),
        CalibrationPoint(id: "combat-stop", key: "S", label: "หยุดแอนิเมชัน (Stop)", xPct: 0.9580, yPct: 0.7550, radiusPt: 23),
        CalibrationPoint(id: "combat-heroes", key: "Space", label: "ล็อกเป้าฮีโร่ (Heroes)", xPct: 0.9580, yPct: 0.8880, radiusPt: 23),
        CalibrationPoint(id: "combat-tp", key: "T", label: "วาร์ป TP Scroll", xPct: 0.9560, yPct: 0.6680, radiusPt: 23),
        CalibrationPoint(id: "item-1", key: "1", label: "ไอเทมช่อง 1", xPct: 0.6130, yPct: 0.8650, radiusPt: 20),
        CalibrationPoint(id: "item-2", key: "2", label: "ไอเทมช่อง 2", xPct: 0.6550, yPct: 0.8650, radiusPt: 20),
        CalibrationPoint(id: "item-3", key: "3", label: "ไอเทมช่อง 3", xPct: 0.6960, yPct: 0.8650, radiusPt: 20),
        CalibrationPoint(id: "item-4", key: "4", label: "ไอเทมช่อง 4", xPct: 0.6130, yPct: 0.9310, radiusPt: 20),
        CalibrationPoint(id: "item-5", key: "5", label: "ไอเทมช่อง 5", xPct: 0.6550, yPct: 0.9310, radiusPt: 20),
        CalibrationPoint(id: "item-6", key: "6", label: "ไอเทมช่อง 6", xPct: 0.6960, yPct: 0.9310, radiusPt: 20),
        CalibrationPoint(id: "item-neutral", key: "N", label: "ไอเทมป่า (Neutral)", xPct: 0.7310, yPct: 0.8500, radiusPt: 16),
        CalibrationPoint(id: "eco-shop", key: "B", label: "เปิดร้านค้า (Shop)", xPct: 0.9480, yPct: 0.0460, radiusPt: 24),
        CalibrationPoint(id: "eco-quickbuy", key: "F5", label: "ซื้อด่วน (Quickbuy)", xPct: 0.8900, yPct: 0.0990, radiusPt: 22),
        CalibrationPoint(id: "eco-courier", key: "F3", label: "เรียกคูเรียร์ (Courier)", xPct: 0.9120, yPct: 0.1690, radiusPt: 22),
        CalibrationPoint(id: "cam-minimap-expand", key: "Tab", label: "ขยายแผนที่ (Minimap)", xPct: 0.1660, yPct: 0.0330, radiusPt: 16),
        CalibrationPoint(id: "comm-ping", key: "G", label: "ปิงตำแหน่ง (Ping)", xPct: 0.0600, yPct: 0.2410, radiusPt: 18),
        CalibrationPoint(id: "comm-chat", key: "Enter", label: "แชททีม (Chat)", xPct: 0.1100, yPct: 0.2410, radiusPt: 18)
    ]

    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(red: 0.043, green: 0.051, blue: 0.067).ignoresSafeArea()
            PointerLockRepresentable(lockEnabled: pointerLockEnabled)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            if !isTotpUnlocked {
                VStack(spacing: 14) {
                    Text("ยืนยันตัวตน Google Authenticator")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                    Text("บัญชี: earth85201@gmail.com")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Color.green.opacity(0.9))
                    Text("กรอกรหัส 6 หลักจาก Google Authenticator เพื่อเปิดใช้งานครั้งแรก 1 ครั้ง")
                        .font(.system(size: 12))
                        .foregroundColor(Color.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                    TextField("รหัส 6 หลัก", text: $totpInput)
                        .keyboardType(.numberPad)
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                        .frame(maxWidth: 220)
                    if !totpFeedback.isEmpty {
                        Text(totpFeedback)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.red)
                    }
                    Button("ปลดล็อกใช้งาน") {
                        let res = TOTPAuthManager.shared.verifyAndUnlock(totpInput)
                        if res.ok {
                            isTotpUnlocked = true
                            runtime.startInputEngineIfNeeded()
                        } else {
                            totpFeedback = res.message
                        }
                    }
                    .font(.system(size: 14, weight: .bold))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color(red: 0.13, green: 0.72, blue: 0.37))
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .padding(24)
                .background(Color(red: 0.08, green: 0.10, blue: 0.14))
                .cornerRadius(14)
                .padding(24)
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dota2 M4 Companion")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                        Text("iPad Air 11\" (M4) · 2360×1640 px · Slide Over / Stage Manager")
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

                        Text(runtime.panDirectionText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.green.opacity(0.9))

                        Text(runtime.statusText)
                            .font(.system(size: 11))
                            .foregroundColor(Color.white.opacity(0.75))

                        HStack(spacing: 8) {
                            Button("โหมดทาบจุดเต็มจอ 1:1") {
                                showCalibrationOverlay = true
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color(red: 0.851, green: 0.267, blue: 0.212))
                            .foregroundColor(.white)
                            .cornerRadius(8)

                            Button("เชื่อมต่อ BLE Bridge") {
                                runtime.startBleBridgeScan()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.14))
                            .foregroundColor(.white)
                            .cornerRadius(8)

                            Button(pointerLockEnabled ? "ปิด Pointer Lock" : "Pointer Lock") {
                                pointerLockEnabled.toggle()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(pointerLockEnabled ? Color.orange.opacity(0.85) : Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                    }
                    .padding(14)
                    .background(Color(red: 0.071, green: 0.082, blue: 0.110))
                    .cornerRadius(10)

                    // Practical Standalone Mode Guide
                    VStack(alignment: .leading, spacing: 6) {
                        Text("วิธีใช้แอปแยกควบคุม Dota 2 Mobile (ตามข้อจำกัด iPadOS)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                        Text("• ฟรี (ไม่ซื้ออุปกรณ์): กด 'โหมดทาบจุดเต็มจอ 1:1' เพื่อช่วยตั้งค่า iPadOS Switch Control / AssistiveTouch ให้คีย์บอร์ดแตะจุดสกิลในเกมได้แม่นยำ")
                        Text("• ครบทุกฟีเจอร์แบบไม่แก้เกม: ต่อบอร์ด ESP32-S3 (~150฿) แล้วกด 'เชื่อมต่อ BLE Bridge' + เปิดแอปนี้แบบ Stage Manager คู่เกม จะเลื่อนขอบจอและกดทุกปุ่มได้ 100%")
                        Text("• ฟรี + เลื่อนขอบจอ Edge Panning 100%: ใช้ KSign ฉีดไฟล์ Dota2M4KeyMapper_ARM64.dylib เข้า .ipa ตัวเกมโดยตรง")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.8))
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
                        Text("ปุ่มคีย์ลัดที่ตั้งไว้ (25 ปุ่ม)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)

                        ForEach(calibrationPoints) { item in
                            HStack {
                                Text(item.label)
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.white.opacity(0.85))
                                Spacer()
                                Text(item.key)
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
        }
        .fullScreenCover(isPresented: $showCalibrationOverlay) {
            FullscreenCalibrationView(
                runtime: runtime,
                points: calibrationPoints,
                onClose: { showCalibrationOverlay = false }
            )
        }
        .onAppear {
            if isTotpUnlocked {
                runtime.startInputEngineIfNeeded()
            }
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
