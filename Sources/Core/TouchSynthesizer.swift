// TouchSynthesizer.swift
// Direct C-ABI Bridge to RealTouchBridge.m + Unified Dylib Runtime Bootstrapper

import UIKit

@_silgen_name("dota2m4_touch_begin")
private func dota2m4_touch_begin(_ fingerId: Int, _ x: Double, _ y: Double)

@_silgen_name("dota2m4_touch_move")
private func dota2m4_touch_move(_ fingerId: Int, _ x: Double, _ y: Double)

@_silgen_name("dota2m4_touch_end")
private func dota2m4_touch_end(_ fingerId: Int)

@objc public final class Dota2M4TouchBridge: NSObject, TouchSynthesizerBridge {
    /// True when running inside Dota 2 Mobile (.dylib), false inside the standalone companion app.
    @objc public var enableUIKitInjection: Bool = true

    @objc(beginTouch:x:y:) public func beginTouch(fingerId: Int, x: Double, y: Double) {
        if enableUIKitInjection {
            dota2m4_touch_begin(fingerId, x, y)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Notification.Name("Dota2M4TouchBegan"),
                object: nil,
                userInfo: ["fingerId": fingerId, "x": CGFloat(x), "y": CGFloat(y)]
            )
        }
    }

    @objc(moveTouch:x:y:) public func moveTouch(fingerId: Int, x: Double, y: Double) {
        if enableUIKitInjection {
            dota2m4_touch_move(fingerId, x, y)
        }
    }

    @objc(endTouch:) public func endTouch(fingerId: Int) {
        if enableUIKitInjection {
            dota2m4_touch_end(fingerId)
        }
    }

    @objc(tapTouch:x:y:durationMs:) public func tap(fingerId: Int, x: Double, y: Double, durationMs: Int) {
        beginTouch(fingerId: fingerId, x: x, y: y)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(durationMs)) { [weak self] in
            self?.endTouch(fingerId: fingerId)
        }
    }

    @objc(quickcastTouch:fromX:fromY:toX:toY:) public func quickcastDrag(fingerId: Int, fromX: Double, fromY: Double, toX: Double, toY: Double) {
        beginTouch(fingerId: fingerId, x: fromX, y: fromY)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(26)) { [weak self] in
            self?.moveTouch(fingerId: fingerId, x: toX, y: toY)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(36)) { [weak self] in
                self?.endTouch(fingerId: fingerId)
            }
        }
    }
}

/// Keeps strong references and wires EdgePanController + KeymapEngine + RealTouchBridge
/// automatically when Dota2M4KeyMapper_ARM64.dylib is injected into Dota 2 Mobile via KSign.
@objc(Dota2M4DylibRuntime)
public final class Dota2M4DylibRuntime: NSObject {
    private static var sharedInstance: Dota2M4DylibRuntime?

    private let bridge = Dota2M4TouchBridge()
    private let edgePan = EdgePanController()
    private let keymap = KeymapEngine()

    @objc public static func start() {
        if sharedInstance != nil { return }
        let runtime = Dota2M4DylibRuntime()
        sharedInstance = runtime
        runtime.boot()
    }

    private func boot() {
        bridge.enableUIKitInjection = true
        edgePan.showFloatingToggle = true
        edgePan.touchBridge = bridge
        keymap.touchBridge = bridge

        keymap.virtualCursorProvider = { [weak self] in
            self?.edgePan.currentVirtualCursor ?? CGPoint(x: 590, y: 410)
        }
        keymap.isEnabledProvider = { [weak self] in
            self?.edgePan.isGameplayInputActive ?? true
        }
        keymap.onRecenterCamera = { [weak self] in
            self?.edgePan.recenterCameraOnHero()
        }

        edgePan.joystickCenterPctProvider = { [weak self] in
            self?.keymap.joystickCenterPct() ?? CGPoint(x: 0.130, y: 0.832)
        }
        edgePan.bindingsProvider = { [weak self] in
            self?.keymap.bindings ?? []
        }
        edgePan.onBindingMoved = { [weak self] id, xPct, yPct in
            self?.keymap.updateBinding(id: id, xPct: xPct, yPct: yPct)
        }
        edgePan.onSaveBindings = { [weak self] in
            self?.keymap.saveOffsets()
        }
        edgePan.onResetBindings = { [weak self] in
            self?.keymap.resetOffsets()
        }
        edgePan.onMouseAuxButton = { [weak self] hid, pressed in
            self?.keymap.dispatch(hidUsage: hid, pressed: pressed)
        }

        edgePan.startListening()
        keymap.startKeyboardCapture()
        NSLog("[Dota2M4Mapper] Runtime active: Minimap EdgePan + Live HUD Calibrator + UIKit Touch Injector")
    }
}
