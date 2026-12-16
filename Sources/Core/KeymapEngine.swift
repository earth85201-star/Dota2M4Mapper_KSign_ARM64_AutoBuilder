// KeymapEngine.swift
// Exact USB HID GCKeyCode.rawValue Key Dispatcher + Persistent Live Coordinate Storage
// Profile: Dota 2 PC Standard (QWER) (24 bindings)

import UIKit
import GameController

public enum BindingTriggerMode: String {
    case tap, quickcast, hold, joystick, macro
}

public struct MacroTouchStep {
    public let xPct: CGFloat
    public let yPct: CGFloat
    public let delayMs: Int
}

public struct KeyBinding {
    public let id: String
    public let hidUsage: Int
    public let keyName: String
    public let label: String
    public let mode: BindingTriggerMode
    public var xPct: CGFloat
    public var yPct: CGFloat
    public let radiusPt: CGFloat
    public let aimRangePt: CGFloat
    public let needsCtrl: Bool
    public let needsAlt: Bool
    public let needsShift: Bool
    public let macroSteps: [MacroTouchStep]
}

@objc public final class KeymapEngine: NSObject {
    private static let savedCoordsKey = "Dota2M4_CustomCoords_v1"
    private let recenterHidUsage: Int = 58

    @objc public var useFullScreenOutputCoords: Bool = false
    @objc public weak var touchBridge: TouchSynthesizerBridge?
    public var virtualCursorProvider: (() -> CGPoint)?
    public var isEnabledProvider: (() -> Bool)?
    public var onRecenterCamera: (() -> Void)?

    private let defaultBindings: [KeyBinding] = [
        KeyBinding(id: "joy-move", hidUsage: -2, keyName: "RMB / WASD", label: "เดิน / Right-Click Move", mode: .joystick, xPct: 0.1300, yPct: 0.8320, radiusPt: 76, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-q", hidUsage: 20, keyName: "Q", label: "สกิล 1 (Shrapnel)", mode: .quickcast, xPct: 0.7770, yPct: 0.7920, radiusPt: 32, aimRangePt: 95, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-w", hidUsage: 26, keyName: "W", label: "สกิล 2 (Take Aim)", mode: .tap, xPct: 0.8120, yPct: 0.7060, radiusPt: 32, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "skill-r", hidUsage: 21, keyName: "R", label: "อัลติเมท (Assassinate)", mode: .quickcast, xPct: 0.8880, yPct: 0.6730, radiusPt: 36, aimRangePt: 115, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "lvl-q", hidUsage: 20, keyName: "Ctrl+Q", label: "อัปเลเวลสกิล 1 (+)", mode: .tap, xPct: 0.8110, yPct: 0.8070, radiusPt: 16, aimRangePt: 0, needsCtrl: true, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "lvl-w", hidUsage: 26, keyName: "Ctrl+W", label: "อัปเลเวลสกิล 2 (+)", mode: .tap, xPct: 0.8420, yPct: 0.7360, radiusPt: 16, aimRangePt: 0, needsCtrl: true, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-attack", hidUsage: 4, keyName: "A", label: "โจมตีปกติ (Attack)", mode: .tap, xPct: 0.8930, yPct: 0.8340, radiusPt: 50, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-lasthit", hidUsage: 6, keyName: "C", label: "ลาสครีป (Last Hit)", mode: .tap, xPct: 0.7060, yPct: 0.7550, radiusPt: 24, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-stop", hidUsage: 22, keyName: "S", label: "หยุดแอนิเมชัน (Stop)", mode: .tap, xPct: 0.9580, yPct: 0.7550, radiusPt: 23, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-heroes", hidUsage: 44, keyName: "Space", label: "ล็อกเป้าฮีโร่ (Heroes)", mode: .tap, xPct: 0.9580, yPct: 0.8880, radiusPt: 23, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "combat-tp", hidUsage: 23, keyName: "T", label: "วาร์ป TP Scroll", mode: .tap, xPct: 0.9560, yPct: 0.6680, radiusPt: 23, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-1", hidUsage: 30, keyName: "1", label: "ไอเทมช่อง 1", mode: .quickcast, xPct: 0.6130, yPct: 0.8650, radiusPt: 20, aimRangePt: 90, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-2", hidUsage: 31, keyName: "2", label: "ไอเทมช่อง 2", mode: .tap, xPct: 0.6550, yPct: 0.8650, radiusPt: 20, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-3", hidUsage: 32, keyName: "3", label: "ไอเทมช่อง 3", mode: .tap, xPct: 0.6960, yPct: 0.8650, radiusPt: 20, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-4", hidUsage: 33, keyName: "4", label: "ไอเทมช่อง 4", mode: .tap, xPct: 0.6130, yPct: 0.9310, radiusPt: 20, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-5", hidUsage: 34, keyName: "5", label: "ไอเทมช่อง 5", mode: .tap, xPct: 0.6550, yPct: 0.9310, radiusPt: 20, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-6", hidUsage: 35, keyName: "6", label: "ไอเทมช่อง 6", mode: .tap, xPct: 0.6960, yPct: 0.9310, radiusPt: 20, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "item-neutral", hidUsage: 17, keyName: "N", label: "ไอเทมป่า (Neutral)", mode: .tap, xPct: 0.7310, yPct: 0.8500, radiusPt: 16, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-shop", hidUsage: 5, keyName: "B", label: "เปิดร้านค้า (Shop)", mode: .tap, xPct: 0.9480, yPct: 0.0460, radiusPt: 24, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-quickbuy", hidUsage: 62, keyName: "F5", label: "ซื้อด่วน (Quickbuy)", mode: .tap, xPct: 0.8900, yPct: 0.0990, radiusPt: 22, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "eco-courier", hidUsage: 60, keyName: "F3", label: "เรียกคูเรียร์ (Courier)", mode: .tap, xPct: 0.9120, yPct: 0.1690, radiusPt: 22, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "cam-minimap-expand", hidUsage: 43, keyName: "Tab", label: "ขยายแผนที่ (Minimap)", mode: .tap, xPct: 0.1660, yPct: 0.0330, radiusPt: 16, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "comm-ping", hidUsage: 10, keyName: "G", label: "ปิงตำแหน่ง (Ping)", mode: .tap, xPct: 0.0600, yPct: 0.2410, radiusPt: 18, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: []),
        KeyBinding(id: "comm-chat", hidUsage: 40, keyName: "Enter", label: "แชททีม (Chat)", mode: .tap, xPct: 0.1100, yPct: 0.2410, radiusPt: 18, aimRangePt: 0, needsCtrl: false, needsAlt: false, needsShift: false, macroSteps: [])
    ]

    public var bindings: [KeyBinding] = []

    public override init() {
        super.init()
        self.bindings = defaultBindings
        loadSavedOffsets()
    }

    public func loadSavedOffsets() {
        bindings = defaultBindings
        guard let saved = UserDefaults.standard.dictionary(forKey: KeymapEngine.savedCoordsKey) as? [String: [Double]] else {
            return
        }
        for i in 0..<bindings.count {
            if let pair = saved[bindings[i].id], pair.count == 2 {
                bindings[i].xPct = CGFloat(min(max(0.01, pair[0]), 0.99))
                bindings[i].yPct = CGFloat(min(max(0.01, pair[1]), 0.99))
            }
        }
    }

    public func updateBinding(id: String, xPct: CGFloat, yPct: CGFloat) {
        if let idx = bindings.firstIndex(where: { $0.id == id }) {
            bindings[idx].xPct = min(max(0.01, xPct), 0.99)
            bindings[idx].yPct = min(max(0.01, yPct), 0.99)
        }
    }

    public func saveOffsets() {
        var dict: [String: [Double]] = [:]
        for item in bindings {
            dict[item.id] = [Double(item.xPct), Double(item.yPct)]
        }
        UserDefaults.standard.set(dict, forKey: KeymapEngine.savedCoordsKey)
    }

    public func resetOffsets() {
        bindings = defaultBindings
        UserDefaults.standard.removeObject(forKey: KeymapEngine.savedCoordsKey)
    }

    public func joystickCenterPct() -> CGPoint {
        if let joy = bindings.first(where: { $0.mode == .joystick }) {
            return CGPoint(x: joy.xPct, y: joy.yPct)
        }
        return CGPoint(x: 0.130, y: 0.832)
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
            if let enabledFn = self.isEnabledProvider, !enabledFn() { return }

            let hid = Int(keyCode.rawValue)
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

    private func currentWindowSize() -> CGSize {
        if useFullScreenOutputCoords {
            return CGSize(width: 1180, height: 820)
        }
        if let win = EdgePanController.findGameWindow() {
            return win.bounds.size
        }
        return CGSize(width: 1180, height: 820)
    }

    public func dispatch(hidUsage: Int, ctrlHeld: Bool = false, altHeld: Bool = false, shiftHeld: Bool = false, pressed: Bool) {
        guard hidUsage != 0 else { return }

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

        let size = currentWindowSize()
        let tx = Double(size.width * match.xPct)
        let ty = Double(size.height * match.yPct)
        let fingerId = (abs(match.id.hashValue) % 6) + 3

        switch match.mode {
        case .tap:
            if pressed {
                touchBridge?.tap(fingerId: fingerId, x: tx, y: ty, durationMs: 48)
            }
        case .quickcast:
            if pressed {
                let cursor = virtualCursorProvider?() ?? CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                let angle = atan2(cursor.y - size.height * 0.5, cursor.x - size.width * 0.5)
                let aimX = tx + Double(cos(angle) * match.aimRangePt)
                let aimY = ty + Double(sin(angle) * match.aimRangePt)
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
                        let sx = Double(size.width * step.xPct)
                        let sy = Double(size.height * step.yPct)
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
