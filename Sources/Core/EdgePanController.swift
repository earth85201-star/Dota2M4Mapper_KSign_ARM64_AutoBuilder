// EdgePanController.swift
// Target: iPad Air 11" (M4) (1180x820 pt @2x · 60Hz)

import UIKit
import GameController

@objc public protocol TouchSynthesizerBridge: AnyObject {
    func beginTouch(fingerId: Int, at point: CGPoint)
    func moveTouch(fingerId: Int, to point: CGPoint)
    func endTouch(fingerId: Int)
    func tap(fingerId: Int, at point: CGPoint, durationMs: Int)
    func quickcastDrag(fingerId: Int, from start: CGPoint, to end: CGPoint)
}

@objc public final class EdgePanController: NSObject {
    private let screenBounds = CGSize(width: 1180, height: 820)
    private let edgeZonePt: CGFloat = 34
    private let panSpeed: CGFloat = 2.60
    private let curveMode: String = "smooth"
    private let smoothingFactor: CGFloat = 0.78

    private let safeAnchor = CGPoint(x: 590, y: 377)
    private let maxDragRadiusPt: CGFloat = 160
    private let joystickCenter = CGPoint(x: 153, y: 682)
    private let joystickRadiusPt: CGFloat = 76

    public private(set) var currentVirtualCursor = CGPoint(x: 590, y: 410)
    private var activeDragOffset = CGPoint.zero
    private var isCameraPanning = false
    private var isCameraGripHeld = false
    private var isRightClickMoveHeld = false
    private var displayLink: CADisplayLink?

    @objc public weak var touchBridge: TouchSynthesizerBridge?

    @objc public func startListening() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mouseDidConnect(_:)),
            name: .GCMouseDidConnect,
            object: nil
        )
        if let mouse = GCMouse.current {
            bindMouse(mouse)
        }
        setupDisplayLoop()
    }

    private func setupDisplayLoop() {
        let link = CADisplayLink(target: self, selector: #selector(stepFrame))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: 60,
                maximum: 60,
                preferred: 60
            )
        }
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    @objc private func mouseDidConnect(_ notification: Notification) {
        if let mouse = notification.object as? GCMouse {
            bindMouse(mouse)
        }
    }

    private func bindMouse(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }

        input.mouseMovedHandler = { [weak self] _, deltaX, deltaY in
            guard let self = self else { return }
            if self.isCameraGripHeld && true {
                let sign: CGFloat = 1.0
                self.injectCameraDragDelta(dx: CGFloat(deltaX) * sign, dy: CGFloat(-deltaY) * sign)
                return
            }
            self.currentVirtualCursor.x = min(max(0, self.currentVirtualCursor.x + CGFloat(deltaX)), self.screenBounds.width)
            self.currentVirtualCursor.y = min(max(0, self.currentVirtualCursor.y - CGFloat(deltaY)), self.screenBounds.height)

            if self.isRightClickMoveHeld && true {
                self.updateRightClickJoystickVector()
            }
        }

        input.middleButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, true else { return }
            self.isCameraGripHeld = pressed
            if pressed {
                self.beginCameraDrag()
            } else {
                self.endCameraDrag()
            }
        }

        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, true else { return }
            self.isRightClickMoveHeld = pressed
            if pressed {
                self.updateRightClickJoystickVector()
            } else {
                self.touchBridge?.endTouch(fingerId: 2)
            }
        }
    }

    @objc private func stepFrame() {
        guard true, !isCameraGripHeld else { return }

        var vx: CGFloat = 0
        var vy: CGFloat = 0

        if currentVirtualCursor.x <= edgeZonePt {
            vx = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.x)
        } else if currentVirtualCursor.x >= screenBounds.width - edgeZonePt {
            vx = normalizedEdgeIntensity(currentVirtualCursor.x - (screenBounds.width - edgeZonePt))
        }

        if currentVirtualCursor.y <= edgeZonePt {
            vy = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.y)
        } else if currentVirtualCursor.y >= screenBounds.height - edgeZonePt {
            vy = normalizedEdgeIntensity(currentVirtualCursor.y - (screenBounds.height - edgeZonePt))
        }

        if vx != 0 || vy != 0 {
            if !isCameraPanning {
                beginCameraDrag()
            }
            let stepX = -vx * panSpeed * 4.2
            let stepY = -vy * panSpeed * 4.2
            injectCameraDragDelta(dx: stepX, dy: stepY)
        } else if isCameraPanning {
            endCameraDrag()
        }
    }

    private func normalizedEdgeIntensity(_ depth: CGFloat) -> CGFloat {
        let t = min(max(depth / max(edgeZonePt, 1), 0), 1)
        switch curveMode {
        case "snappy": return sqrt(t)
        case "smooth": return t * t * (3 - 2 * t)
        default: return t
        }
    }

    private func beginCameraDrag() {
        isCameraPanning = true
        activeDragOffset = .zero
        touchBridge?.beginTouch(fingerId: 1, at: safeAnchor)
    }

    private func injectCameraDragDelta(dx: CGFloat, dy: CGFloat) {
        activeDragOffset.x += dx * smoothingFactor
        activeDragOffset.y += dy * smoothingFactor

        let dist = hypot(activeDragOffset.x, activeDragOffset.y)
        if dist >= maxDragRadiusPt {
            touchBridge?.endTouch(fingerId: 1)
            activeDragOffset = .zero
            touchBridge?.beginTouch(fingerId: 1, at: safeAnchor)
            return
        }
        let target = CGPoint(x: safeAnchor.x + activeDragOffset.x, y: safeAnchor.y + activeDragOffset.y)
        touchBridge?.moveTouch(fingerId: 1, to: target)
    }

    private func endCameraDrag() {
        isCameraPanning = false
        activeDragOffset = .zero
        touchBridge?.endTouch(fingerId: 1)
    }

    private func updateRightClickJoystickVector() {
        let heroCenter = CGPoint(x: screenBounds.width * 0.5, y: screenBounds.height * 0.5)
        let dx = currentVirtualCursor.x - heroCenter.x
        let dy = currentVirtualCursor.y - heroCenter.y
        let angle = atan2(dy, dx)
        let target = CGPoint(
            x: joystickCenter.x + cos(angle) * joystickRadiusPt * 0.85,
            y: joystickCenter.y + sin(angle) * joystickRadiusPt * 0.85
        )
        touchBridge?.moveTouch(fingerId: 2, to: target)
    }
}
