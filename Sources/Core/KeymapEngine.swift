// KeymapEngine.swift
// Profile: Dota 2 PC Standard (QWER) (24 bindings)

import UIKit
import GameController

public enum BindingTriggerMode: String {
    case tap, quickcast, hold, joystick, macro
}

public struct KeyBinding {
    public let id: String
    public let keyCode: String
    public let label: String
    public let mode: BindingTriggerMode
    public let point: CGPoint
    public let radiusPt: CGFloat
    public let aimRangePt: CGFloat
    public let modifiers: [String]
}

@objc public final class KeymapEngine: NSObject {
    @objc public weak var touchBridge: TouchSynthesizerBridge?
    public var virtualCursorProvider: (() -> CGPoint)?

    public let bindings: [KeyBinding] = [
        KeyBinding(id: "joy-move", keyCode: "Mouse2", label: "เดิน / Right-Click Move", mode: .joystick, point: CGPoint(x: 153, y: 682), radiusPt: 76, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "skill-q", keyCode: "KeyQ", label: "สกิล 1 (Shrapnel)", mode: .quickcast, point: CGPoint(x: 923, y: 654), radiusPt: 34, aimRangePt: 95, modifiers: []),
        KeyBinding(id: "skill-w", keyCode: "KeyW", label: "สกิล 2 (Take Aim)", mode: .tap, point: CGPoint(x: 964, y: 584), radiusPt: 34, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "skill-r", keyCode: "KeyR", label: "อัลติเมท (Assassinate)", mode: .quickcast, point: CGPoint(x: 1048, y: 554), radiusPt: 38, aimRangePt: 115, modifiers: []),
        KeyBinding(id: "lvl-q", keyCode: "KeyQ", label: "อัปเลเวลสกิล 1 (+)", mode: .tap, point: CGPoint(x: 957, y: 660), radiusPt: 18, aimRangePt: 0, modifiers: ["ctrl"]),
        KeyBinding(id: "lvl-w", keyCode: "KeyW", label: "อัปเลเวลสกิล 2 (+)", mode: .tap, point: CGPoint(x: 995, y: 604), radiusPt: 18, aimRangePt: 0, modifiers: ["ctrl"]),
        KeyBinding(id: "combat-attack", keyCode: "KeyA", label: "โจมตีปกติ (Attack)", mode: .tap, point: CGPoint(x: 1053, y: 685), radiusPt: 52, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "combat-lasthit", keyCode: "KeyC", label: "ลาสครีป (Last Hit)", mode: .tap, point: CGPoint(x: 833, y: 619), radiusPt: 26, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "combat-stop", keyCode: "KeyS", label: "หยุดแอนิเมชัน (Stop)", mode: .tap, point: CGPoint(x: 1133, y: 623), radiusPt: 26, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "combat-heroes", keyCode: "Space", label: "ล็อกเป้าฮีโร่ (Heroes)", mode: .tap, point: CGPoint(x: 1133, y: 731), radiusPt: 26, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "combat-tp", keyCode: "KeyT", label: "วาร์ป TP Scroll", mode: .tap, point: CGPoint(x: 1128, y: 554), radiusPt: 26, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-1", keyCode: "Digit1", label: "ไอเทมช่อง 1", mode: .quickcast, point: CGPoint(x: 722, y: 707), radiusPt: 22, aimRangePt: 90, modifiers: []),
        KeyBinding(id: "item-2", keyCode: "Digit2", label: "ไอเทมช่อง 2", mode: .tap, point: CGPoint(x: 772, y: 707), radiusPt: 22, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-3", keyCode: "Digit3", label: "ไอเทมช่อง 3", mode: .tap, point: CGPoint(x: 820, y: 707), radiusPt: 22, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-4", keyCode: "Digit4", label: "ไอเทมช่อง 4", mode: .tap, point: CGPoint(x: 722, y: 764), radiusPt: 22, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-5", keyCode: "Digit5", label: "ไอเทมช่อง 5", mode: .tap, point: CGPoint(x: 772, y: 764), radiusPt: 22, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-6", keyCode: "Digit6", label: "ไอเทมช่อง 6", mode: .tap, point: CGPoint(x: 820, y: 764), radiusPt: 22, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "item-neutral", keyCode: "KeyN", label: "ไอเทมป่า (Neutral)", mode: .tap, point: CGPoint(x: 864, y: 699), radiusPt: 18, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "eco-shop", keyCode: "KeyB", label: "เปิดร้านค้า (Shop)", mode: .tap, point: CGPoint(x: 1119, y: 38), radiusPt: 26, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "eco-quickbuy", keyCode: "F5", label: "ซื้อด่วน (Quickbuy)", mode: .tap, point: CGPoint(x: 1050, y: 82), radiusPt: 24, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "eco-courier", keyCode: "F3", label: "เรียกคูเรียร์ (Courier)", mode: .tap, point: CGPoint(x: 1076, y: 139), radiusPt: 24, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "cam-minimap-expand", keyCode: "Tab", label: "ขยายแผนที่ (Minimap)", mode: .tap, point: CGPoint(x: 196, y: 27), radiusPt: 18, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "comm-ping", keyCode: "KeyG", label: "ปิงตำแหน่ง (Ping)", mode: .tap, point: CGPoint(x: 72, y: 201), radiusPt: 20, aimRangePt: 0, modifiers: []),
        KeyBinding(id: "comm-chat", keyCode: "Enter", label: "แชททีม (Chat)", mode: .tap, point: CGPoint(x: 130, y: 201), radiusPt: 20, aimRangePt: 0, modifiers: [])
    ]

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
            let codeName = String(describing: keyCode)
            let ctrlHeld = input.button(forKeyCode: .leftControl)?.isPressed ?? false
            self.dispatch(keyCode: codeName, ctrlHeld: ctrlHeld, pressed: pressed)
        }
    }

    public func dispatch(keyCode: String, ctrlHeld: Bool, pressed: Bool) {
        guard let match = bindings.first(where: { binding in
            binding.keyCode.caseInsensitiveCompare(keyCode) == .orderedSame &&
            binding.modifiers.contains("ctrl") == ctrlHeld
        }) else { return }

        let fingerId = abs(match.id.hashValue % 7) + 3
        switch match.mode {
        case .tap:
            if pressed {
                touchBridge?.tap(fingerId: fingerId, at: match.point, durationMs: 28)
            }
        case .quickcast:
            if pressed {
                let cursor = virtualCursorProvider?() ?? CGPoint(x: 590, y: 410)
                let angle = atan2(cursor.y - 410, cursor.x - 590)
                let aimTarget = CGPoint(
                    x: match.point.x + cos(angle) * match.aimRangePt,
                    y: match.point.y + sin(angle) * match.aimRangePt
                )
                touchBridge?.quickcastDrag(fingerId: fingerId, from: match.point, to: aimTarget)
            }
        case .hold:
            if pressed {
                touchBridge?.beginTouch(fingerId: fingerId, at: match.point)
            } else {
                touchBridge?.endTouch(fingerId: fingerId)
            }
        case .macro, .joystick:
            if pressed {
                touchBridge?.tap(fingerId: fingerId, at: match.point, durationMs: 32)
            }
        }
    }
}
