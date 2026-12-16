// KeymapEngine.swift
// Exact USB HID GCKeyCode.rawValue Key Dispatcher + PC Aim-Cast Engine + Full In-Game CRUD Storage
// Profile: Dota 2 PC Standard (QWER) (25 bindings)

import UIKit
import GameController

public enum BindingTriggerMode: String, Codable {
    case tap, aimcast, quickcast, hold, joystick, macro
}

public struct MacroTouchStep: Codable {
    public let xPct: CGFloat
    public let yPct: CGFloat
    public let delayMs: Int
}

public struct KeyBinding: Codable {
    public let id: String
    public var hidUsage: Int
    public var keyName: String
    public var label: String
    public var mode: BindingTriggerMode
    public var xPct: CGFloat
    public var yPct: CGFloat
    public var radiusPt: CGFloat
    public var aimRangePt: CGFloat
    public var needsCtrl: Bool
    public var needsAlt: Bool
    public var needsShift: Bool
    public var macroSteps: [MacroTouchStep]
    public var isDeviceCalibrated: Bool = false

    public init(
        id: String,
        hidUsage: Int,
        keyName: String,
        label: String,
        mode: BindingTriggerMode,
        xPct: CGFloat,
        yPct: CGFloat,
        radiusPt: CGFloat,
        aimRangePt: CGFloat,
        needsCtrl: Bool,
        needsAlt: Bool,
        needsShift: Bool,
        macroSteps: [MacroTouchStep],
        isDeviceCalibrated: Bool = false
    ) {
        self.id = id
        self.hidUsage = hidUsage
        self.keyName = keyName
        self.label = label
        self.mode = mode
        self.xPct = xPct
        self.yPct = yPct
        self.radiusPt = radiusPt
        self.aimRangePt = aimRangePt
        self.needsCtrl = needsCtrl
        self.needsAlt = needsAlt
        self.needsShift = needsShift
        self.macroSteps = macroSteps
        self.isDeviceCalibrated = isDeviceCalibrated
    }

    private enum CodingKeys: String, CodingKey {
        case id, hidUsage, keyName, label, mode, xPct, yPct, radiusPt, aimRangePt, needsCtrl, needsAlt, needsShift, macroSteps, isDeviceCalibrated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        hidUsage = try c.decode(Int.self, forKey: .hidUsage)
        keyName = try c.decode(String.self, forKey: .keyName)
        label = try c.decode(String.self, forKey: .label)
        mode = try c.decode(BindingTriggerMode.self, forKey: .mode)
        xPct = try c.decode(CGFloat.self, forKey: .xPct)
        yPct = try c.decode(CGFloat.self, forKey: .yPct)
        radiusPt = try c.decode(CGFloat.self, forKey: .radiusPt)
        aimRangePt = try c.decode(CGFloat.self, forKey: .aimRangePt)
        needsCtrl = try c.decode(Bool.self, forKey: .needsCtrl)
        needsAlt = try c.decode(Bool.self, forKey: .needsAlt)
        needsShift = try c.decode(Bool.self, forKey: .needsShift)
        macroSteps = try c.decodeIfPresent([MacroTouchStep].self, forKey: .macroSteps) ?? []
        isDeviceCalibrated = try c.decodeIfPresent(Bool.self, forKey: .isDeviceCalibrated) ?? false
    }
}

@objc public final class KeymapEngine: NSObject {
    private static let savedBindingsKey = "Dota2M4_SavedBindingsJSON_v3"
    private let recenterHidUsage: Int = 58
    private let escHidUsage: Int = 41
    private let aimFingerId: Int = 8

    @objc public var useFullScreenOutputCoords: Bool = false
    @objc public weak var touchBridge: TouchSynthesizerBridge?
    public var virtualCursorProvider: (() -> CGPoint)?
    public var isEnabledProvider: (() -> Bool)?
    public var cancelZonePctProvider: (() -> CGPoint)?
    public var cancelScreenPointProvider: (() -> CGPoint)?
    public var onRecenterCamera: (() -> Void)?
    public var onAimStateChanged: ((KeyBinding?) -> Void)?
    public var onAuthKeyInput: ((Int) -> Bool)?
    public var onStopAutoWalk: (() -> Void)?

    public private(set) var activeAimBinding: KeyBinding? = nil
    private var aimSessionToken: Int = 0
    private var currentAimTouchPt: CGPoint = .zero
    private var isCancelGliding: Bool = false
    private var keyCaptureCallback: ((Int, String) -> Void)?

    private let defaultBindings: [KeyBinding] = [
        KeyBinding(id: "joy-move", hidUsage: -2, keyName: "RMB / WASD", label: "เดิน / Right-Click Move", mode: .joystick, xPct: 0.1300, yPct: 0.8320, radiusPt: 76, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-q", hidUsage: 20, keyName: "Q", label: "สกิล 1 (Skill 1)", mode: .aimcast, xPct: 0.7820, yPct: 0.8060, radiusPt: 30, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-w", hidUsage: 26, keyName: "W", label: "สกิล 2 (Skill 2)", mode: .aimcast, xPct: 0.8070, yPct: 0.7310, radiusPt: 30, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-e", hidUsage: 8, keyName: "E", label: "สกิล 3 (Skill 3)", mode: .aimcast, xPct: 0.8580, yPct: 0.6810, radiusPt: 30, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-r", hidUsage: 21, keyName: "R", label: "อัลติเมท (Ultimate)", mode: .aimcast, xPct: 0.9190, yPct: 0.6780, radiusPt: 32, aimRangePt: 115, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "lvl-q", hidUsage: 20, keyName: "Ctrl+Q", label: "อัปเลเวลสกิล 1 (+)", mode: .tap, xPct: 0.8110, yPct: 0.8070, radiusPt: 16, aimRangePt: 105, needsCtrl: true, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "lvl-w", hidUsage: 26, keyName: "Ctrl+W", label: "อัปเลเวลสกิล 2 (+)", mode: .tap, xPct: 0.8420, yPct: 0.7360, radiusPt: 16, aimRangePt: 105, needsCtrl: true, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-attack", hidUsage: 4, keyName: "A", label: "โจมตีปกติ (Attack)", mode: .tap, xPct: 0.8930, yPct: 0.8340, radiusPt: 50, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-lasthit", hidUsage: 6, keyName: "C", label: "ลาสครีป (Last Hit)", mode: .tap, xPct: 0.7060, yPct: 0.7550, radiusPt: 24, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-stop", hidUsage: 22, keyName: "S", label: "หยุดแอนิเมชัน (Stop)", mode: .tap, xPct: 0.9580, yPct: 0.7550, radiusPt: 23, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-heroes", hidUsage: 44, keyName: "Space", label: "ล็อกเป้าฮีโร่ (Heroes)", mode: .tap, xPct: 0.9580, yPct: 0.8880, radiusPt: 23, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-tp", hidUsage: 23, keyName: "T", label: "วาร์ป TP Scroll", mode: .tap, xPct: 0.9560, yPct: 0.6680, radiusPt: 23, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-1", hidUsage: 30, keyName: "1", label: "ไอเทมช่อง 1", mode: .quickcast, xPct: 0.6130, yPct: 0.8650, radiusPt: 20, aimRangePt: 90, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-2", hidUsage: 31, keyName: "2", label: "ไอเทมช่อง 2", mode: .tap, xPct: 0.6550, yPct: 0.8650, radiusPt: 20, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-3", hidUsage: 32, keyName: "3", label: "ไอเทมช่อง 3", mode: .tap, xPct: 0.6960, yPct: 0.8650, radiusPt: 20, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-4", hidUsage: 33, keyName: "4", label: "ไอเทมช่อง 4", mode: .tap, xPct: 0.6130, yPct: 0.9310, radiusPt: 20, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-5", hidUsage: 34, keyName: "5", label: "ไอเทมช่อง 5", mode: .tap, xPct: 0.6550, yPct: 0.9310, radiusPt: 20, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-6", hidUsage: 35, keyName: "6", label: "ไอเทมช่อง 6", mode: .tap, xPct: 0.6960, yPct: 0.9310, radiusPt: 20, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-neutral", hidUsage: 17, keyName: "N", label: "ไอเทมป่า (Neutral)", mode: .tap, xPct: 0.7310, yPct: 0.8500, radiusPt: 16, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-shop", hidUsage: 5, keyName: "B", label: "เปิดร้านค้า (Shop)", mode: .tap, xPct: 0.9480, yPct: 0.0460, radiusPt: 24, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-quickbuy", hidUsage: 62, keyName: "F5", label: "ซื้อด่วน (Quickbuy)", mode: .tap, xPct: 0.8900, yPct: 0.0990, radiusPt: 22, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-courier", hidUsage: 60, keyName: "F3", label: "เรียกคูเรียร์ (Courier)", mode: .tap, xPct: 0.9120, yPct: 0.1690, radiusPt: 22, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "cam-minimap-expand", hidUsage: 43, keyName: "Tab", label: "ขยายแผนที่ (Minimap)", mode: .tap, xPct: 0.1660, yPct: 0.0330, radiusPt: 16, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "comm-ping", hidUsage: 10, keyName: "G", label: "ปิงตำแหน่ง (Ping)", mode: .tap, xPct: 0.0600, yPct: 0.2410, radiusPt: 18, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "comm-chat", hidUsage: 40, keyName: "Enter", label: "แชททีม (Chat)", mode: .tap, xPct: 0.1100, yPct: 0.2410, radiusPt: 18, aimRangePt: 105, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: [])
    ]

    public var bindings: [KeyBinding] = []

    public override init() {
        super.init()
        self.bindings = defaultBindings
        loadSavedBindings()
    }

    public func loadSavedBindings() {
        if let data = UserDefaults.standard.data(forKey: KeymapEngine.savedBindingsKey),
           let decoded = try? JSONDecoder().decode([KeyBinding].self, from: data),
           !decoded.isEmpty {
            bindings = decoded
        } else {
            bindings = defaultBindings
        }
    }

    public func saveBindings() {
        if let data = try? JSONEncoder().encode(bindings) {
            UserDefaults.standard.set(data, forKey: KeymapEngine.savedBindingsKey)
        }
    }

    public func resetBindings() {
        cancelAimCast()
        bindings = defaultBindings
        UserDefaults.standard.removeObject(forKey: KeymapEngine.savedBindingsKey)
    }

    public func updateBinding(id: String, xPct: CGFloat, yPct: CGFloat) {
        if let idx = bindings.firstIndex(where: { $0.id == id }) {
            bindings[idx].xPct = min(max(0.01, xPct), 0.99)
            bindings[idx].yPct = min(max(0.01, yPct), 0.99)
            bindings[idx].isDeviceCalibrated = true
        }
    }

    public func updateBindingRadius(id: String, radiusPt: CGFloat) {
        if let idx = bindings.firstIndex(where: { $0.id == id }) {
            bindings[idx].radiusPt = min(max(14, radiusPt), 96)
        }
    }

    public func addCustomBinding(hidUsage: Int, keyName: String, mode: BindingTriggerMode, aimRangePt: CGFloat, radiusPt: CGFloat) {
        let newId = "custom-\(Int(Date().timeIntervalSince1970 * 1000))"
        let binding = KeyBinding(
            id: newId,
            hidUsage: hidUsage,
            keyName: keyName,
            label: "ปุ่มกำหนดเอง (\(keyName))",
            mode: mode,
            xPct: 0.50,
            yPct: 0.54,
            radiusPt: min(max(14, radiusPt), 96),
            aimRangePt: aimRangePt,
            needsCtrl: false,
            needsAlt: false,
            needsShift: false,
            macroSteps: [],
            isDeviceCalibrated: true
        )
        bindings.append(binding)
        saveBindings()
    }

    public func updateBindingMeta(id: String, hidUsage: Int, keyName: String, mode: BindingTriggerMode, aimRangePt: CGFloat, radiusPt: CGFloat) {
        if let idx = bindings.firstIndex(where: { $0.id == id }) {
            bindings[idx].hidUsage = hidUsage
            bindings[idx].keyName = keyName
            bindings[idx].mode = mode
            bindings[idx].aimRangePt = aimRangePt
            bindings[idx].radiusPt = min(max(14, radiusPt), 96)
            bindings[idx].needsCtrl = false
            bindings[idx].needsAlt = false
            bindings[idx].needsShift = false
            saveBindings()
        }
    }

    public func deleteBinding(id: String) {
        if activeAimBinding?.id == id {
            cancelAimCast()
        }
        bindings.removeAll(where: { $0.id == id })
        saveBindings()
    }

    public func beginKeyCapture(_ callback: @escaping (Int, String) -> Void) {
        keyCaptureCallback = callback
    }

    public func cancelKeyCapture() {
        keyCaptureCallback = nil
    }

    public func joystickCenterPct() -> CGPoint {
        if let joy = bindings.first(where: { $0.mode == .joystick }) {
            return CGPoint(x: joy.xPct, y: joy.yPct)
        }
        return CGPoint(x: 0.130, y: 0.832)
    }

    public func joystickScreenCenter() -> CGPoint {
        if let joy = bindings.first(where: { $0.mode == .joystick }) {
            return screenPoint(for: joy)
        }
        let metrics = currentScreenMetrics()
        return metrics.project(refPct: CGPoint(x: 0.130, y: 0.832))
    }

    public static func humanKeyName(forHidUsage hid: Int) -> String {
        switch hid {
        case 4...29:
            let scalar = UnicodeScalar(65 + (hid - 4))!
            return String(Character(scalar))
        case 30...38:
            return "\(hid - 29)"
        case 39: return "0"
        case 40: return "Enter"
        case 41: return "Esc"
        case 42: return "Del"
        case 43: return "Tab"
        case 44: return "Space"
        case 45: return "-"
        case 46: return "="
        case 47: return "["
        case 48: return "]"
        case 51: return ";"
        case 52: return "'"
        case 53: return "`"
        case 54: return ","
        case 55: return "."
        case 56: return "/"
        case 58...69: return "F\(hid - 57)"
        case -3: return "M3"
        case -4: return "M4"
        case -5: return "M5"
        default: return "K\(hid)"
        }
    }

    @objc public func startKeyboardCapture() {
        NotificationCenter.default.addObserver(
            forName: .GCKeyboardDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let kb = note.object as? GCKeyboard {
                self?.attachKeyboard(kb)
            }
        }
        if let kb = GCKeyboard.coalesced {
            attachKeyboard(kb)
        }
    }

    private func attachKeyboard(_ keyboard: GCKeyboard) {
        keyboard.keyboardInput?.keyChangedHandler = { [weak self] input, _, keyCode, pressed in
            guard let self = self else { return }
            let hid = Int(keyCode.rawValue)

            // Live Key Capture inside In-Game EDIT Modal (ignores standalone modifier keys 224..231)
            if let capture = self.keyCaptureCallback {
                if pressed && (hid < 224 || hid > 231) {
                    self.keyCaptureCallback = nil
                    let name = KeymapEngine.humanKeyName(forHidUsage: hid)
                    DispatchQueue.main.async {
                        capture(hid, name)
                    }
                }
                return
            }

            if let enabledFn = self.isEnabledProvider, !enabledFn() {
                if pressed, let authHandler = self.onAuthKeyInput {
                    DispatchQueue.main.async {
                        _ = authHandler(hid)
                    }
                }
                return
            }

            let ctrlHeld = (input.button(forKeyCode: .leftControl)?.isPressed ?? false) ||
                           (input.button(forKeyCode: .rightControl)?.isPressed ?? false)
            let altHeld = (input.button(forKeyCode: .leftAlt)?.isPressed ?? false) ||
                          (input.button(forKeyCode: .rightAlt)?.isPressed ?? false)
            let shiftHeld = (input.button(forKeyCode: .leftShift)?.isPressed ?? false) ||
                            (input.button(forKeyCode: .rightShift)?.isPressed ?? false)

            DispatchQueue.main.async {
                self.dispatch(hidUsage: hid, ctrlHeld: ctrlHeld, altHeld: altHeld, shiftHeld: shiftHeld, pressed: pressed)
            }
        }
    }

    private func currentScreenMetrics() -> AdaptiveScreenMetrics {
        return AdaptiveScreenMetrics.current(for: EdgePanController.findGameWindow(), useReferenceSpace: useFullScreenOutputCoords)
    }

    public func screenPoint(for binding: KeyBinding) -> CGPoint {
        let metrics = currentScreenMetrics()
        return metrics.resolve(xPct: binding.xPct, yPct: binding.yPct, isDeviceCalibrated: binding.isDeviceCalibrated)
    }

    // MARK: - True PC Dota 2 Skill Aim-Cast (1st press hold & aim -> Left-Click cast -> 2nd press/RMB/Esc cancel)
    private func beginAimCast(_ binding: KeyBinding) {
        if isCancelGliding {
            touchBridge?.cancelTouch(fingerId: aimFingerId)
            isCancelGliding = false
        }
        aimSessionToken += 1
        let token = aimSessionToken

        activeAimBinding = binding
        let metrics = currentScreenMetrics()
        let size = metrics.bounds
        let originPt = screenPoint(for: binding)
        currentAimTouchPt = originPt

        touchBridge?.beginTouch(fingerId: aimFingerId, x: Double(originPt.x), y: Double(originPt.y))
        onAimStateChanged?(binding)

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(22)) { [weak self] in
            guard let self = self, self.aimSessionToken == token, self.activeAimBinding?.id == binding.id else { return }
            let cursor = self.virtualCursorProvider?() ?? CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            self.updateAimCursor(cursor)
        }
    }

    public func updateAimCursor(_ cursor: CGPoint) {
        guard let aim = activeAimBinding, !isCancelGliding else { return }
        let metrics = currentScreenMetrics()
        let size = metrics.bounds
        let originPt = screenPoint(for: aim)

        let dx = cursor.x - size.width * 0.5
        let dy = cursor.y - size.height * 0.5
        let dist = hypot(dx, dy)
        let maxScreenRadius = max(1, min(size.width, size.height) * 0.42)
        let normDist = min(1.0, dist / maxScreenRadius)
        let baseRange = max(55, aim.aimRangePt > 0 ? aim.aimRangePt : 105)
        let range = metrics.scaledDistance(baseRange, min: 36, max: 180)
        let angle = atan2(dy, dx)

        let aimX = min(max(4, originPt.x + cos(angle) * range * normDist), size.width - 4)
        let aimY = min(max(4, originPt.y + sin(angle) * range * normDist), size.height - 4)
        currentAimTouchPt = CGPoint(x: aimX, y: aimY)
        touchBridge?.moveTouch(fingerId: aimFingerId, x: Double(aimX), y: Double(aimY))
    }

    public func confirmAimCast(at cursor: CGPoint?) {
        guard activeAimBinding != nil else { return }
        if let pt = cursor {
            updateAimCursor(pt)
        }
        aimSessionToken += 1
        isCancelGliding = false
        activeAimBinding = nil
        onAimStateChanged?(nil)
        touchBridge?.endTouch(fingerId: aimFingerId)
    }

    public func cancelAimCast() {
        guard activeAimBinding != nil else { return }
        aimSessionToken += 1
        let token = aimSessionToken
        isCancelGliding = true
        activeAimBinding = nil
        onAimStateChanged?(nil)

        let metrics = currentScreenMetrics()
        let size = metrics.bounds
        let targetPt: CGPoint
        if let provided = cancelScreenPointProvider?() {
            targetPt = provided
        } else {
            let cancelPct = cancelZonePctProvider?() ?? CGPoint(x: 0.910, y: 0.310)
            targetPt = metrics.project(refPct: cancelPct)
        }
        let startPt = (currentAimTouchPt.x > 0 || currentAimTouchPt.y > 0)
            ? currentAimTouchPt
            : metrics.project(refPct: CGPoint(x: 0.85, y: 0.80))

        func stepPt(_ t: CGFloat) -> CGPoint {
            return CGPoint(
                x: startPt.x + (targetPt.x - startPt.x) * t,
                y: startPt.y + (targetPt.y - startPt.y) * t
            )
        }

        // Smooth 4-step drag into the Red Cancel (X) zone + native UITouchPhaseCancelled abort so the skill NEVER casts!
        let p1 = stepPt(0.35)
        currentAimTouchPt = p1
        touchBridge?.moveTouch(fingerId: aimFingerId, x: Double(p1.x), y: Double(p1.y))

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(18)) { [weak self] in
            guard let self = self, self.aimSessionToken == token else { return }
            let p2 = stepPt(0.70)
            self.currentAimTouchPt = p2
            self.touchBridge?.moveTouch(fingerId: self.aimFingerId, x: Double(p2.x), y: Double(p2.y))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(36)) { [weak self] in
            guard let self = self, self.aimSessionToken == token else { return }
            self.currentAimTouchPt = targetPt
            self.touchBridge?.moveTouch(fingerId: self.aimFingerId, x: Double(targetPt.x), y: Double(targetPt.y))
            NotificationCenter.default.post(
                name: Notification.Name("Dota2M4TouchBegan"),
                object: nil,
                userInfo: ["fingerId": 99, "x": targetPt.x, "y": targetPt.y]
            )
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(56)) { [weak self] in
            guard let self = self, self.aimSessionToken == token else { return }
            let dwellX = min(size.width - 2, targetPt.x + 1.0)
            let dwellY = min(size.height - 2, targetPt.y + 1.0)
            self.currentAimTouchPt = CGPoint(x: dwellX, y: dwellY)
            self.touchBridge?.moveTouch(fingerId: self.aimFingerId, x: Double(dwellX), y: Double(dwellY))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(96)) { [weak self] in
            guard let self = self, self.aimSessionToken == token else { return }
            self.isCancelGliding = false
            self.touchBridge?.cancelTouch(fingerId: self.aimFingerId)
        }
    }

    public func dispatch(hidUsage: Int, ctrlHeld: Bool = false, altHeld: Bool = false, shiftHeld: Bool = false, pressed: Bool) {
        guard hidUsage != 0 else { return }

        // Esc cancels active PC Aim-Cast & stops auto-walk immediately
        if hidUsage == escHidUsage && pressed {
            onStopAutoWalk?()
            if activeAimBinding != nil {
                cancelAimCast()
                return
            }
        }

        // F1 (or configured recenter key): lift Minimap Edge-Pan hold & snap camera back to hero
        if hidUsage == recenterHidUsage && !ctrlHeld && !altHeld && !shiftHeld {
            if pressed {
                onRecenterCamera?()
            }
            return
        }

        guard let match = bindings.first(where: { binding in
            binding.hidUsage == hidUsage &&
            binding.needsCtrl == ctrlHeld &&
            binding.needsAlt == altHeld &&
            binding.needsShift == shiftHeld
        }) else { return }

        if pressed && (hidUsage == 22 || match.mode == .tap || match.mode == .quickcast) {
            onStopAutoWalk?()
        }

        let metrics = currentScreenMetrics()
        let size = metrics.bounds
        let pt = screenPoint(for: match)
        let tx = Double(pt.x)
        let ty = Double(pt.y)
        let fingerId = (abs(match.id.hashValue) % 5) + 3

        switch match.mode {
        case .aimcast:
            if pressed {
                if activeAimBinding?.id == match.id {
                    // 2nd press of same skill key -> Cancel aiming cleanly!
                    cancelAimCast()
                } else if activeAimBinding != nil {
                    // Switching from one aimable skill to another: finish cancel glide first, then begin new skill
                    cancelAimCast()
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(130)) { [weak self] in
                        guard let self = self, self.activeAimBinding == nil else { return }
                        self.beginAimCast(match)
                    }
                } else {
                    beginAimCast(match)
                }
            }
        case .tap:
            if pressed {
                touchBridge?.tap(fingerId: fingerId, x: tx, y: ty, durationMs: 48)
            }
        case .quickcast:
            if pressed {
                let cursor = virtualCursorProvider?() ?? CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                let dx = cursor.x - size.width * 0.5
                let dy = cursor.y - size.height * 0.5
                let maxScreenRadius = max(1, min(size.width, size.height) * 0.42)
                let normDist = min(1.0, hypot(dx, dy) / maxScreenRadius)
                let baseRange = max(55, match.aimRangePt > 0 ? match.aimRangePt : 100)
                let range = metrics.scaledDistance(baseRange, min: 36, max: 180)
                let angle = atan2(dy, dx)
                let aimX = Double(min(max(4, pt.x + cos(angle) * range * normDist), size.width - 4))
                let aimY = Double(min(max(4, pt.y + sin(angle) * range * normDist), size.height - 4))
                touchBridge?.quickcastDrag(fingerId: fingerId, fromX: tx, fromY: ty, toX: aimX, toY: aimY)
            }
        case .hold:
            if pressed {
                touchBridge?.beginTouch(fingerId: fingerId, x: tx, y: ty)
            } else {
                touchBridge?.endTouch(fingerId: fingerId)
            }
        case .macro:
            if pressed {
                if match.macroSteps.isEmpty {
                    touchBridge?.tap(fingerId: fingerId, x: tx, y: ty, durationMs: 48)
                } else {
                    for (idx, step) in match.macroSteps.enumerated() {
                        let sPt = metrics.resolve(xPct: step.xPct, yPct: step.yPct, isDeviceCalibrated: match.isDeviceCalibrated)
                        let sx = Double(sPt.x)
                        let sy = Double(sPt.y)
                        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(step.delayMs)) { [weak self] in
                            self?.touchBridge?.tap(fingerId: fingerId + idx, x: sx, y: sy, durationMs: 42)
                        }
                    }
                }
            }
        case .joystick:
            if pressed {
                touchBridge?.tap(fingerId: fingerId, x: tx, y: ty, durationMs: 48)
            }
        }
    }
}
