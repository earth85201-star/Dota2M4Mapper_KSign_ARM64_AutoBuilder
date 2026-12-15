// TouchSynthesizer.swift
// Safe Swift Touch Bridge for both Standalone App & KSign Dylib Injection

import UIKit

@objc public final class Dota2M4TouchBridge: NSObject, TouchSynthesizerBridge {
    private var activeTouches: [Int: CGPoint] = [:]

    @objc public func beginTouch(fingerId: Int, at point: CGPoint) {
        activeTouches[fingerId] = point
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Notification.Name("Dota2M4TouchBegan"),
                object: nil,
                userInfo: ["fingerId": fingerId, "x": point.x, "y": point.y]
            )
        }
    }

    @objc public func moveTouch(fingerId: Int, to point: CGPoint) {
        activeTouches[fingerId] = point
    }

    @objc public func endTouch(fingerId: Int) {
        activeTouches.removeValue(forKey: fingerId)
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
