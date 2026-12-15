// EdgePanController.swift
// Dual-Mode PC Mouse Edge Panning (UIHoverGestureRecognizer + GCMouse) for iPad Air 11" (M4)

import UIKit
import GameController

@objc public protocol TouchSynthesizerBridge: AnyObject {
    @objc(beginTouch:x:y:) func beginTouch(fingerId: Int, x: Double, y: Double)
    @objc(moveTouch:x:y:) func moveTouch(fingerId: Int, x: Double, y: Double)
    @objc(endTouch:) func endTouch(fingerId: Int)
    @objc(tapTouch:x:y:durationMs:) func tap(fingerId: Int, x: Double, y: Double, durationMs: Int)
    @objc(quickcastTouch:fromX:fromY:toX:toY:) func quickcastDrag(fingerId: Int, fromX: Double, fromY: Double, toX: Double, toY: Double)
}

@objc public final class EdgePanController: NSObject, UIGestureRecognizerDelegate {
    private let edgeZonePt: CGFloat = 34
    private let panSpeed: CGFloat = 2.60
    private let curveMode: String = "smooth"
    private let smoothingFactor: CGFloat = 0.78

    private let safeAnchorXPct: CGFloat = 0.5000
    private let safeAnchorYPct: CGFloat = 0.4600
    private let maxDragRadiusPt: CGFloat = 160
    private let joyXPct: CGFloat = 0.1300
    private let joyYPct: CGFloat = 0.8320
    private let joystickRadiusPt: CGFloat = 76

    public private(set) var currentVirtualCursor = CGPoint(x: 590, y: 410)
    private var activeScreenBounds = CGSize(width: 1180, height: 820)
    private var hasLiveCursor = false
    private var activeDragOffset = CGPoint.zero
    private var isCameraPanning = false
    private var isCameraGripHeld = false
    private var isRightClickMoveHeld = false
    private var displayLink: CADisplayLink?
    private weak var attachedWindow: UIWindow?
    private var statusButton: UIButton?

    @objc public var isEnabled: Bool = true
    @objc public var showFloatingToggle: Bool = true
    @objc public var useFullScreenOutputCoords: Bool = false
    @objc public weak var touchBridge: TouchSynthesizerBridge?
    public var onMouseAuxButton: ((Int, Bool) -> Void)?
    public var onPanDirectionChanged: ((String) -> Void)?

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
        attachHoverToGameWindow(retriesLeft: 12)
    }

    private func findActiveWindow() -> UIWindow? {
        for scene in UIApplication.shared.connectedScenes {
            if let ws = scene as? UIWindowScene {
                if let kw = ws.windows.first(where: { $0.isKeyWindow }) {
                    return kw
                }
                if let first = ws.windows.first {
                    return first
                }
            }
        }
        return nil
    }

    private func attachHoverToGameWindow(retriesLeft: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard let window = self.findActiveWindow() else {
                if retriesLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        self.attachHoverToGameWindow(retriesLeft: retriesLeft - 1)
                    }
                }
                return
            }

            if self.attachedWindow === window { return }
            self.attachedWindow = window
            self.activeScreenBounds = window.bounds.size

            // Attach UIHoverGestureRecognizer so Edge Panning works with ANY iPadOS mouse/trackpad
            // even without Pointer Lock!
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(self.handleHover(_:)))
            hover.delegate = self
            window.addGestureRecognizer(hover)

            if self.showFloatingToggle {
                self.installStatusIndicator(in: window)
            }
        }
    }

    private func installStatusIndicator(in window: UIWindow) {
        if statusButton != nil { return }
        let btn = UIButton(type: .system)
        btn.setTitle("M4 ON", for: .normal)
        btn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        btn.setTitleColor(.white, for: .normal)
        btn.backgroundColor = UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.82)
        btn.layer.cornerRadius = 6
        btn.frame = CGRect(x: max(12, window.bounds.width * 0.5 - 32), y: 6, width: 64, height: 22)
        btn.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]
        btn.addTarget(self, action: #selector(toggleEnabled), for: .touchUpInside)
        window.addSubview(btn)
        self.statusButton = btn
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        statusButton?.setTitle(isEnabled ? "M4 ON" : "M4 OFF", for: .normal)
        statusButton?.backgroundColor = isEnabled
            ? UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.82)
            : UIColor(white: 0.2, alpha: 0.75)
        if !isEnabled {
            endCameraDrag()
        }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        guard let window = gesture.view else { return }
        activeScreenBounds = window.bounds.size
        let pt = gesture.location(in: window)
        switch gesture.state {
        case .began, .changed:
            currentVirtualCursor = pt
            hasLiveCursor = true
            if isRightClickMoveHeld && true && isEnabled {
                updateRightClickJoystickVector()
            }
        case .ended, .cancelled:
            hasLiveCursor = false
            if isCameraPanning {
                endCameraDrag()
            }
        default:
            break
        }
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
            guard let self = self, self.isEnabled else { return }
            if self.isCameraGripHeld && true {
                let sign: CGFloat = 1.0
                self.injectCameraDragDelta(dx: CGFloat(deltaX) * sign, dy: CGFloat(-deltaY) * sign)
                return
            }
            self.hasLiveCursor = true
            self.currentVirtualCursor.x = min(max(0, self.currentVirtualCursor.x + CGFloat(deltaX)), self.activeScreenBounds.width)
            self.currentVirtualCursor.y = min(max(0, self.currentVirtualCursor.y - CGFloat(deltaY)), self.activeScreenBounds.height)

            if self.isRightClickMoveHeld && true {
                self.updateRightClickJoystickVector()
            }
        }

        input.middleButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, self.isEnabled else { return }
            if true {
                self.isCameraGripHeld = pressed
                if pressed {
                    self.beginCameraDrag()
                } else {
                    self.endCameraDrag()
                }
            }
            self.onMouseAuxButton?(-3, pressed)
        }

        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, self.isEnabled, true else { return }
            self.isRightClickMoveHeld = pressed
            if pressed {
                self.beginRightClickJoystick()
                self.updateRightClickJoystickVector()
            } else {
                self.touchBridge?.endTouch(fingerId: 2)
            }
        }

        if let aux = input.auxiliaryButtons {
            if aux.count > 0 {
                aux[0].pressedChangedHandler = { [weak self] _, _, pressed in
                    guard let self = self, self.isEnabled else { return }
                    self.onMouseAuxButton?(-4, pressed)
                }
            }
            if aux.count > 1 {
                aux[1].pressedChangedHandler = { [weak self] _, _, pressed in
                    guard let self = self, self.isEnabled else { return }
                    self.onMouseAuxButton?(-5, pressed)
                }
            }
        }
    }

    private func outputBoundsSize() -> CGSize {
        if useFullScreenOutputCoords {
            return CGSize(width: 1180, height: 820)
        }
        return activeScreenBounds
    }

    private func currentSafeAnchor() -> CGPoint {
        let out = outputBoundsSize()
        return CGPoint(
            x: out.width * safeAnchorXPct,
            y: out.height * safeAnchorYPct
        )
    }

    @objc private func stepFrame() {
        guard isEnabled, true, hasLiveCursor, !isCameraGripHeld else { return }

        let w = activeScreenBounds.width
        let h = activeScreenBounds.height
        var vx: CGFloat = 0
        var vy: CGFloat = 0

        if currentVirtualCursor.x <= edgeZonePt {
            vx = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.x)
        } else if currentVirtualCursor.x >= w - edgeZonePt {
            vx = normalizedEdgeIntensity(currentVirtualCursor.x - (w - edgeZonePt))
        }

        if currentVirtualCursor.y <= edgeZonePt {
            vy = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.y)
        } else if currentVirtualCursor.y >= h - edgeZonePt {
            vy = normalizedEdgeIntensity(currentVirtualCursor.y - (h - edgeZonePt))
        }

        if vx != 0 || vy != 0 {
            if !isCameraPanning {
                beginCameraDrag()
            }
            let dirX = vx < 0 ? "ซ้าย" : (vx > 0 ? "ขวา" : "")
            let dirY = vy < 0 ? "บน" : (vy > 0 ? "ล่าง" : "")
            onPanDirectionChanged?("Edge Pan กำลังเลื่อนแผนที่ -> \(dirY)\(dirX)")
            let stepX = -vx * panSpeed * 4.5
            let stepY = -vy * panSpeed * 4.5
            injectCameraDragDelta(dx: stepX, dy: stepY)
        } else if isCameraPanning {
            endCameraDrag()
            onPanDirectionChanged?("Edge Pan: พร้อมทำงาน (เลื่อนเมาส์แตะขอบจอ)")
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
        let anchor = currentSafeAnchor()
        touchBridge?.beginTouch(fingerId: 1, x: Double(anchor.x), y: Double(anchor.y))
    }

    private func injectCameraDragDelta(dx: CGFloat, dy: CGFloat) {
        activeDragOffset.x += dx * smoothingFactor
        activeDragOffset.y += dy * smoothingFactor

        let anchor = currentSafeAnchor()
        let dist = hypot(activeDragOffset.x, activeDragOffset.y)
        if dist >= maxDragRadiusPt {
            touchBridge?.endTouch(fingerId: 1)
            activeDragOffset = .zero
            touchBridge?.beginTouch(fingerId: 1, x: Double(anchor.x), y: Double(anchor.y))
            return
        }
        let targetX = Double(anchor.x + activeDragOffset.x)
        let targetY = Double(anchor.y + activeDragOffset.y)
        touchBridge?.moveTouch(fingerId: 1, x: targetX, y: targetY)
    }

    private func endCameraDrag() {
        isCameraPanning = false
        activeDragOffset = .zero
        touchBridge?.endTouch(fingerId: 1)
    }

    private func beginRightClickJoystick() {
        let out = outputBoundsSize()
        let jx = Double(out.width * joyXPct)
        let jy = Double(out.height * joyYPct)
        touchBridge?.beginTouch(fingerId: 2, x: jx, y: jy)
    }

    private func updateRightClickJoystickVector() {
        let out = outputBoundsSize()
        let heroCenter = CGPoint(x: activeScreenBounds.width * 0.5, y: activeScreenBounds.height * 0.5)
        let dx = currentVirtualCursor.x - heroCenter.x
        let dy = currentVirtualCursor.y - heroCenter.y
        let angle = atan2(dy, dx)
        let jx = out.width * joyXPct
        let jy = out.height * joyYPct
        let targetX = Double(jx + cos(angle) * joystickRadiusPt * 0.85)
        let targetY = Double(jy + sin(angle) * joystickRadiusPt * 0.85)
        touchBridge?.moveTouch(fingerId: 2, x: targetX, y: targetY)
    }
}
