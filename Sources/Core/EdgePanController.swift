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
    private let smoothingFactor: CGFloat = 0.82

    private let safeAnchorXPct: CGFloat = 0.5000
    private let safeAnchorYPct: CGFloat = 0.3600
    private let maxDragRadiusPt: CGFloat = 150
    private let joyXPct: CGFloat = 0.1300
    private let joyYPct: CGFloat = 0.8320
    private let joystickRadiusPt: CGFloat = 76

    public private(set) var currentVirtualCursor = CGPoint(x: 590, y: 410)
    private var activeScreenBounds = CGSize(width: 1180, height: 820)
    private var hasLiveCursor = false
    private var lastHoverTime: CFTimeInterval = 0
    private var edgeGraceUntil: CFTimeInterval = 0
    private var lastStepTime: CFTimeInterval = 0
    private var smoothedVel = CGPoint.zero
    private var activeDragOffset = CGPoint.zero
    private var activePanFingerId: Int = 1
    private var isCameraPanning = false
    private var isReanchoring = false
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
        let now = CACurrentMediaTime()

        switch gesture.state {
        case .began, .changed:
            currentVirtualCursor = CGPoint(
                x: min(max(0, pt.x), activeScreenBounds.width),
                y: min(max(0, pt.y), activeScreenBounds.height)
            )
            hasLiveCursor = true
            lastHoverTime = now
            edgeGraceUntil = 0
            if isRightClickMoveHeld && true && isEnabled {
                updateRightClickJoystickVector()
            }
        case .ended, .cancelled:
            // On iPadOS, pushing the mouse cursor hard into the bezel/Dock ends UIHover.
            // If the cursor was already inside an edge zone, keep edge-panning cleanly instead of stalling!
            let nearEdge =
                currentVirtualCursor.x <= edgeZonePt + 14 ||
                currentVirtualCursor.x >= activeScreenBounds.width - (edgeZonePt + 14) ||
                currentVirtualCursor.y <= edgeZonePt + 14 ||
                currentVirtualCursor.y >= activeScreenBounds.height - (edgeZonePt + 14)

            if nearEdge && isEnabled {
                edgeGraceUntil = now + 2.5
            } else {
                hasLiveCursor = false
                if isCameraPanning {
                    endCameraDrag()
                }
            }
        default:
            break
        }
    }

    private func setupDisplayLoop() {
        let link = CADisplayLink(target: self, selector: #selector(stepFrame(_:)))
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

            // Avoid fighting UIHoverGestureRecognizer (only integrate raw GCMouse deltas when Pointer Lock is active or hover is silent)
            let now = CACurrentMediaTime()
            if (now - self.lastHoverTime) > 0.06 {
                self.hasLiveCursor = true
                self.edgeGraceUntil = 0
                self.currentVirtualCursor.x = min(max(0, self.currentVirtualCursor.x + CGFloat(deltaX)), self.activeScreenBounds.width)
                self.currentVirtualCursor.y = min(max(0, self.currentVirtualCursor.y - CGFloat(deltaY)), self.activeScreenBounds.height)

                if self.isRightClickMoveHeld && true {
                    self.updateRightClickJoystickVector()
                }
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

    @objc private func stepFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastStepTime > 0 ? min(max(CGFloat(now - lastStepTime), 1.0 / 120.0), 1.0 / 24.0) : (1.0 / 60.0)
        lastStepTime = now

        guard isEnabled, true, hasLiveCursor, !isCameraGripHeld else { return }

        if edgeGraceUntil > 0 && now > edgeGraceUntil {
            hasLiveCursor = false
            edgeGraceUntil = 0
            if isCameraPanning {
                endCameraDrag()
                onPanDirectionChanged?("Edge Pan: พร้อมทำงาน (เลื่อนเมาส์แตะขอบจอ)")
            }
            return
        }

        let w = activeScreenBounds.width
        let h = activeScreenBounds.height
        var targetVx: CGFloat = 0
        var targetVy: CGFloat = 0

        if currentVirtualCursor.x <= edgeZonePt {
            targetVx = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.x)
        } else if currentVirtualCursor.x >= w - edgeZonePt {
            targetVx = normalizedEdgeIntensity(currentVirtualCursor.x - (w - edgeZonePt))
        }

        if currentVirtualCursor.y <= edgeZonePt {
            targetVy = -normalizedEdgeIntensity(edgeZonePt - currentVirtualCursor.y)
        } else if currentVirtualCursor.y >= h - edgeZonePt {
            targetVy = normalizedEdgeIntensity(currentVirtualCursor.y - (h - edgeZonePt))
        }

        // Normalize diagonal velocity so 45-degree corner pan feels identical to PC Dota 2
        let mag = hypot(targetVx, targetVy)
        if mag > 1.0 {
            targetVx /= mag
            targetVy /= mag
        }

        // Smooth PC camera inertia
        let alpha = min(1.0, max(0.18, smoothingFactor * dt * 60.0))
        smoothedVel.x += (targetVx - smoothedVel.x) * alpha
        smoothedVel.y += (targetVy - smoothedVel.y) * alpha
        if abs(smoothedVel.x) < 0.01 && targetVx == 0 { smoothedVel.x = 0 }
        if abs(smoothedVel.y) < 0.01 && targetVy == 0 { smoothedVel.y = 0 }

        if smoothedVel.x != 0 || smoothedVel.y != 0 {
            if isReanchoring { return }
            if !isCameraPanning {
                beginCameraDrag()
            }
            let dirX = targetVx < 0 ? "ซ้าย" : (targetVx > 0 ? "ขวา" : "")
            let dirY = targetVy < 0 ? "บน" : (targetVy > 0 ? "ล่าง" : "")
            if !dirX.isEmpty || !dirY.isEmpty {
                onPanDirectionChanged?("Edge Pan กำลังเลื่อนแผนที่ -> \(dirY)\(dirX)")
            }
            // Drag opposite to look direction (natural touchscreen map pull)
            let ptsPerSec = panSpeed * 185.0
            let stepX = -smoothedVel.x * ptsPerSec * dt
            let stepY = -smoothedVel.y * ptsPerSec * dt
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
        touchBridge?.beginTouch(fingerId: activePanFingerId, x: Double(anchor.x), y: Double(anchor.y))
    }

    private func injectCameraDragDelta(dx: CGFloat, dy: CGFloat) {
        if isReanchoring { return }
        activeDragOffset.x += dx
        activeDragOffset.y += dy

        let out = outputBoundsSize()
        let anchor = currentSafeAnchor()
        let proposedX = anchor.x + activeDragOffset.x
        let proposedY = anchor.y + activeDragOffset.y

        // Keep virtual camera finger strictly inside open battlefield (never hit Minimap/Shop/Skills/Joystick)
        let outOfSafeBox =
            proposedX < out.width * 0.24 ||
            proposedX > out.width * 0.74 ||
            proposedY < out.height * 0.16 ||
            proposedY > out.height * 0.66
        let dist = hypot(activeDragOffset.x, activeDragOffset.y)

        if dist >= maxDragRadiusPt || outOfSafeBox {
            // Clean 24ms lift-and-reanchor with alternating fingerId so UIKit/Unity never snaps camera back
            let finishedFinger = activePanFingerId
            touchBridge?.endTouch(fingerId: finishedFinger)
            activeDragOffset = .zero
            isReanchoring = true
            activePanFingerId = (finishedFinger == 1) ? 9 : 1

            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24)) { [weak self] in
                guard let self = self else { return }
                self.isReanchoring = false
                if self.isCameraPanning && self.isEnabled {
                    let nextAnchor = self.currentSafeAnchor()
                    self.touchBridge?.beginTouch(
                        fingerId: self.activePanFingerId,
                        x: Double(nextAnchor.x),
                        y: Double(nextAnchor.y)
                    )
                }
            }
            return
        }

        touchBridge?.moveTouch(fingerId: activePanFingerId, x: Double(proposedX), y: Double(proposedY))
    }

    private func endCameraDrag() {
        isCameraPanning = false
        isReanchoring = false
        smoothedVel = .zero
        activeDragOffset = .zero
        touchBridge?.endTouch(fingerId: activePanFingerId)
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
