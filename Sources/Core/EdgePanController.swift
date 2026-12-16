// EdgePanController.swift
// PC-Grade Mouse Edge Panning (Minimap Pan + Strict Right-Half Drag) & Live In-Game HUD Calibrator
// Calibrated for iPad Air 11" (M4) 2360x1640 px (1180x820 pt @2x)

import UIKit
import GameController

@objc public protocol TouchSynthesizerBridge: AnyObject {
    @objc(beginTouch:x:y:) func beginTouch(fingerId: Int, x: Double, y: Double)
    @objc(moveTouch:x:y:) func moveTouch(fingerId: Int, x: Double, y: Double)
    @objc(endTouch:) func endTouch(fingerId: Int)
    @objc(tapTouch:x:y:durationMs:) func tap(fingerId: Int, x: Double, y: Double, durationMs: Int)
    @objc(quickcastTouch:fromX:fromY:toX:toY:) func quickcastDrag(fingerId: Int, fromX: Double, fromY: Double, toX: Double, toY: Double)
}

public enum CameraPanMode: Int {
    case minimap = 0     // Slides smoothly inside Top-Left Minimap & holds camera position (Zero hero walking!)
    case rightDrag = 1   // Drags strictly inside Upper-Right terrain (x >= 56%), never enters left-side joystick
}

private final class KeyHandleView: UIView {
    let bindingId: String
    init(bindingId: String, frame: CGRect) {
        self.bindingId = bindingId
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) {
        self.bindingId = ""
        super.init(coder: coder)
    }
}

@objc public final class EdgePanController: NSObject, UIGestureRecognizerDelegate {
    public static let overlayTag: Int = 994200

    private static let panModeKey = "Dota2M4_CameraPanMode_v1"
    private static let minimapRectKey = "Dota2M4_MinimapRect_v1"

    private let edgeZonePt: CGFloat = 34
    private let panSpeed: CGFloat = 2.60
    private let curveMode: String = "smooth"
    private let smoothingFactor: CGFloat = 0.82

    // Strictly right-half anchor so Right-Drag mode NEVER touches left-side movement joystick
    private let safeAnchorXPct: CGFloat = 0.7200
    private let safeAnchorYPct: CGFloat = 0.3600
    private let maxDragRadiusPt: CGFloat = 110
    private let defaultJoyXPct: CGFloat = 0.1300
    private let defaultJoyYPct: CGFloat = 0.8320
    private let joystickRadiusPt: CGFloat = 76

    // Top-Left Minimap normalized rect measured on iPad Air 11" (M4) 2360x1640 screenshot
    private let defaultMinimapRectPct = CGRect(x: 0.036, y: 0.014, width: 0.146, height: 0.202)
    private var minimapRectPct = CGRect(x: 0.036, y: 0.014, width: 0.146, height: 0.202)
    private var minimapCursorPct = CGPoint(x: 0.109, y: 0.115)
    private var isMinimapFingerHeld = false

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
    private var isEditMode = false

    private var displayLink: CADisplayLink?
    private weak var attachedWindow: UIWindow?
    private var toolbarContainer: UIView?
    private var statusButton: UIButton?
    private var modeButton: UIButton?
    private var editButton: UIButton?
    private var actionButton: UIButton?
    private var editOverlayView: UIView?

    @objc public var isEnabled: Bool = true
    @objc public var showFloatingToggle: Bool = true
    @objc public var useFullScreenOutputCoords: Bool = false
    @objc public var cameraPanModeRaw: Int = 0
    @objc public weak var touchBridge: TouchSynthesizerBridge?

    public var isGameplayInputActive: Bool {
        return isEnabled && !isEditMode
    }

    public var cameraPanMode: CameraPanMode {
        return CameraPanMode(rawValue: cameraPanModeRaw) ?? .minimap
    }

    public var onMouseAuxButton: ((Int, Bool) -> Void)?
    public var onPanDirectionChanged: ((String) -> Void)?
    public var joystickCenterPctProvider: (() -> CGPoint)?
    public var bindingsProvider: (() -> [KeyBinding])?
    public var onBindingMoved: ((String, CGFloat, CGFloat) -> Void)?
    public var onSaveBindings: (() -> Void)?
    public var onResetBindings: (() -> Void)?

    public override init() {
        super.init()
        cameraPanModeRaw = UserDefaults.standard.integer(forKey: EdgePanController.panModeKey)
        loadSavedMinimapRect()
    }

    private func loadSavedMinimapRect() {
        if let arr = UserDefaults.standard.array(forKey: EdgePanController.minimapRectKey) as? [Double], arr.count == 4 {
            minimapRectPct = CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
        } else {
            minimapRectPct = defaultMinimapRectPct
        }
        minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)
    }

    private func saveMinimapRect() {
        UserDefaults.standard.set(
            [Double(minimapRectPct.origin.x), Double(minimapRectPct.origin.y), Double(minimapRectPct.width), Double(minimapRectPct.height)],
            forKey: EdgePanController.minimapRectKey
        )
    }

    @objc public func startListening() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mouseDidConnect(_:)),
            name: .GCMouseDidConnect,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTouchRipple(_:)),
            name: Notification.Name("Dota2M4TouchBegan"),
            object: nil
        )
        if let mouse = GCMouse.current {
            bindMouse(mouse)
        }
        setupDisplayLoop()
        attachHoverToGameWindow(retriesLeft: 16)
    }

    public static func findGameWindow() -> UIWindow? {
        var bestWindow: UIWindow?
        var bestArea: CGFloat = -1
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows {
                if w.isHidden || w.alpha < 0.01 { continue }
                if w.windowLevel != .normal { continue }
                let area = w.bounds.width * w.bounds.height
                if area > bestArea || (area == bestArea && w.isKeyWindow) {
                    bestArea = area
                    bestWindow = w
                }
            }
        }
        if let best = bestWindow { return best }
        for scene in UIApplication.shared.connectedScenes {
            if let ws = scene as? UIWindowScene {
                if let kw = ws.windows.first(where: { $0.isKeyWindow }) { return kw }
                if let first = ws.windows.first { return first }
            }
        }
        return nil
    }

    private func attachHoverToGameWindow(retriesLeft: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard let window = EdgePanController.findGameWindow() else {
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

            let hover = UIHoverGestureRecognizer(target: self, action: #selector(self.handleHover(_:)))
            hover.delegate = self
            window.addGestureRecognizer(hover)

            if self.showFloatingToggle {
                self.installFloatingToolbar(in: window)
            }
        }
    }

    private func installFloatingToolbar(in window: UIWindow) {
        if toolbarContainer != nil { return }

        let barW: CGFloat = 248
        let barH: CGFloat = 26
        let container = UIView(frame: CGRect(x: max(12, (window.bounds.width - barW) * 0.5), y: 6, width: barW, height: barH))
        container.tag = EdgePanController.overlayTag
        container.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.84)
        container.layer.cornerRadius = 7
        container.layer.borderWidth = 1
        container.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        container.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

        let onBtn = makeBarButton(frame: CGRect(x: 3, y: 2, width: 58, height: 22), title: "M4 ON", bg: UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.92))
        onBtn.addTarget(self, action: #selector(toggleEnabled), for: .touchUpInside)

        let modeTitle = cameraPanMode == .minimap ? "MAP" : "R-DRAG"
        let modeBg = cameraPanMode == .minimap
            ? UIColor(red: 0.14, green: 0.45, blue: 0.82, alpha: 0.92)
            : UIColor(red: 0.46, green: 0.28, blue: 0.78, alpha: 0.92)
        let mBtn = makeBarButton(frame: CGRect(x: 64, y: 2, width: 62, height: 22), title: modeTitle, bg: modeBg)
        mBtn.addTarget(self, action: #selector(toggleCameraMode), for: .touchUpInside)

        let eBtn = makeBarButton(frame: CGRect(x: 129, y: 2, width: 58, height: 22), title: "EDIT", bg: UIColor(red: 0.82, green: 0.55, blue: 0.10, alpha: 0.92))
        eBtn.addTarget(self, action: #selector(toggleEditMode), for: .touchUpInside)

        let aBtn = makeBarButton(frame: CGRect(x: 190, y: 2, width: 55, height: 22), title: "F1", bg: UIColor(white: 0.22, alpha: 0.92))
        aBtn.addTarget(self, action: #selector(handleActionButton), for: .touchUpInside)

        container.addSubview(onBtn)
        container.addSubview(mBtn)
        container.addSubview(eBtn)
        container.addSubview(aBtn)
        window.addSubview(container)

        self.toolbarContainer = container
        self.statusButton = onBtn
        self.modeButton = mBtn
        self.editButton = eBtn
        self.actionButton = aBtn
    }

    private func makeBarButton(frame: CGRect, title: String, bg: UIColor) -> UIButton {
        let btn = UIButton(type: .system)
        btn.frame = frame
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        btn.setTitleColor(.white, for: .normal)
        btn.backgroundColor = bg
        btn.layer.cornerRadius = 5
        return btn
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        statusButton?.setTitle(isEnabled ? "M4 ON" : "M4 OFF", for: .normal)
        statusButton?.backgroundColor = isEnabled
            ? UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.92)
            : UIColor(white: 0.22, alpha: 0.82)
        if !isEnabled {
            recenterCameraOnHero()
        }
    }

    @objc private func toggleCameraMode() {
        recenterCameraOnHero()
        cameraPanModeRaw = (cameraPanMode == .minimap) ? CameraPanMode.rightDrag.rawValue : CameraPanMode.minimap.rawValue
        UserDefaults.standard.set(cameraPanModeRaw, forKey: EdgePanController.panModeKey)

        let isMap = cameraPanMode == .minimap
        modeButton?.setTitle(isMap ? "MAP" : "R-DRAG", for: .normal)
        modeButton?.backgroundColor = isMap
            ? UIColor(red: 0.14, green: 0.45, blue: 0.82, alpha: 0.92)
            : UIColor(red: 0.46, green: 0.28, blue: 0.78, alpha: 0.92)
        onPanDirectionChanged?(isMap ? "Edge Pan: โหมด MAP (เลื่อนแผนที่เล็ก ไม่เดินตัวละคร)" : "Edge Pan: โหมด R-DRAG (ลากเฉพาะฝั่งขวา)")
    }

    @objc private func handleActionButton() {
        if isEditMode {
            // Reset all keybind & minimap coordinates back to defaults
            minimapRectPct = defaultMinimapRectPct
            minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)
            UserDefaults.standard.removeObject(forKey: EdgePanController.minimapRectKey)
            onResetBindings?()
            rebuildEditOverlay()
        } else {
            recenterCameraOnHero()
        }
    }

    @objc private func toggleEditMode() {
        if isEditMode {
            isEditMode = false
            saveMinimapRect()
            onSaveBindings?()
            editOverlayView?.removeFromSuperview()
            editOverlayView = nil
            editButton?.setTitle("EDIT", for: .normal)
            editButton?.backgroundColor = UIColor(red: 0.82, green: 0.55, blue: 0.10, alpha: 0.92)
            actionButton?.setTitle("F1", for: .normal)
            actionButton?.backgroundColor = UIColor(white: 0.22, alpha: 0.92)
        } else {
            recenterCameraOnHero()
            isEditMode = true
            editButton?.setTitle("SAVE", for: .normal)
            editButton?.backgroundColor = UIColor(red: 0.13, green: 0.65, blue: 0.32, alpha: 0.96)
            actionButton?.setTitle("RST", for: .normal)
            actionButton?.backgroundColor = UIColor(red: 0.65, green: 0.20, blue: 0.20, alpha: 0.92)
            rebuildEditOverlay()
        }
    }

    private func rebuildEditOverlay() {
        editOverlayView?.removeFromSuperview()
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }
        activeScreenBounds = window.bounds.size

        let overlay = UIView(frame: window.bounds)
        overlay.tag = EdgePanController.overlayTag
        overlay.backgroundColor = UIColor.black.withAlphaComponent(0.30)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let hint = UILabel(frame: CGRect(x: max(16, (window.bounds.width - 520) * 0.5), y: 38, width: min(520, window.bounds.width - 32), height: 26))
        hint.text = "ลากวงกลมปุ่มให้ตรงกลางไอคอนในเกม (กรอบฟ้า = แผนที่เล็ก) แล้วกด SAVE"
        hint.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        hint.textColor = .white
        hint.textAlignment = .center
        hint.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        hint.layer.cornerRadius = 6
        hint.layer.masksToBounds = true
        overlay.addSubview(hint)

        // Draggable Minimap Pan Region Box
        let mapFrame = CGRect(
            x: window.bounds.width * minimapRectPct.origin.x,
            y: window.bounds.height * minimapRectPct.origin.y,
            width: window.bounds.width * minimapRectPct.width,
            height: window.bounds.height * minimapRectPct.height
        )
        let mapBox = UIView(frame: mapFrame)
        mapBox.backgroundColor = UIColor(red: 0.14, green: 0.55, blue: 0.95, alpha: 0.22)
        mapBox.layer.borderColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 0.95).cgColor
        mapBox.layer.borderWidth = 2
        mapBox.layer.cornerRadius = 6
        let mapLbl = UILabel(frame: CGRect(x: 4, y: 4, width: max(80, mapFrame.width - 8), height: 18))
        mapLbl.text = "MINIMAP PAN"
        mapLbl.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        mapLbl.textColor = .white
        mapLbl.backgroundColor = UIColor(red: 0.08, green: 0.32, blue: 0.65, alpha: 0.85)
        mapLbl.textAlignment = .center
        mapLbl.layer.cornerRadius = 4
        mapLbl.layer.masksToBounds = true
        mapBox.addSubview(mapLbl)
        let mapPan = UIPanGestureRecognizer(target: self, action: #selector(handleMinimapBoxPan(_:)))
        mapBox.addGestureRecognizer(mapPan)
        overlay.addSubview(mapBox)

        // Draggable Keybind Handles
        let items = bindingsProvider?() ?? []
        for item in items {
            let diameter = max(36, min(116, item.radiusPt * 2.0))
            let cx = window.bounds.width * item.xPct
            let cy = window.bounds.height * item.yPct

            let handle = KeyHandleView(
                bindingId: item.id,
                frame: CGRect(x: cx - diameter * 0.5, y: cy - diameter * 0.5, width: diameter, height: diameter)
            )
            let isJoy = item.mode == .joystick
            handle.backgroundColor = isJoy
                ? UIColor(red: 0.13, green: 0.75, blue: 0.37, alpha: 0.28)
                : UIColor(red: 0.90, green: 0.32, blue: 0.27, alpha: 0.30)
            handle.layer.cornerRadius = diameter * 0.5
            handle.layer.borderWidth = 2
            handle.layer.borderColor = isJoy
                ? UIColor(red: 0.20, green: 0.92, blue: 0.45, alpha: 0.95).cgColor
                : UIColor(red: 1.0, green: 0.48, blue: 0.40, alpha: 0.95).cgColor

            // Exact center crosshair dot
            let dot = UIView(frame: CGRect(x: diameter * 0.5 - 2.5, y: diameter * 0.5 - 2.5, width: 5, height: 5))
            dot.backgroundColor = .white
            dot.layer.cornerRadius = 2.5
            dot.isUserInteractionEnabled = false
            handle.addSubview(dot)

            let lbl = UILabel(frame: CGRect(x: 2, y: diameter * 0.5 - 16, width: diameter - 4, height: 14))
            lbl.text = item.keyName
            lbl.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .bold)
            lbl.textColor = .white
            lbl.textAlignment = .center
            lbl.adjustsFontSizeToFitWidth = true
            lbl.minimumScaleFactor = 0.65
            lbl.isUserInteractionEnabled = false
            handle.addSubview(lbl)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleKeyHandlePan(_:)))
            handle.addGestureRecognizer(pan)
            overlay.addSubview(handle)
        }

        if let toolbar = toolbarContainer {
            window.insertSubview(overlay, belowSubview: toolbar)
        } else {
            window.addSubview(overlay)
        }
        self.editOverlayView = overlay
    }

    @objc private func handleKeyHandlePan(_ gesture: UIPanGestureRecognizer) {
        guard let handle = gesture.view as? KeyHandleView, let superview = handle.superview else { return }
        let delta = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)

        let w = max(1, superview.bounds.width)
        let h = max(1, superview.bounds.height)
        let nx = min(max(12, handle.center.x + delta.x), w - 12)
        let ny = min(max(12, handle.center.y + delta.y), h - 12)
        handle.center = CGPoint(x: nx, y: ny)
        onBindingMoved?(handle.bindingId, nx / w, ny / h)
    }

    @objc private func handleMinimapBoxPan(_ gesture: UIPanGestureRecognizer) {
        guard let box = gesture.view, let superview = box.superview else { return }
        let delta = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)

        let w = max(1, superview.bounds.width)
        let h = max(1, superview.bounds.height)
        var f = box.frame
        f.origin.x = min(max(0, f.origin.x + delta.x), w - f.width)
        f.origin.y = min(max(0, f.origin.y + delta.y), h - f.height)
        box.frame = f

        minimapRectPct = CGRect(x: f.origin.x / w, y: f.origin.y / h, width: f.width / w, height: f.height / h)
        minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)
    }

    @objc private func handleTouchRipple(_ note: Notification) {
        guard showFloatingToggle, !isEditMode else { return }
        guard let window = attachedWindow ?? EdgePanController.findGameWindow(),
              let info = note.userInfo,
              let fingerId = info["fingerId"] as? Int,
              let x = info["x"] as? CGFloat,
              let y = info["y"] as? CGFloat else { return }

        // Show crisp non-interactive visual ring for keybinds (fingerId >= 3) and minimap anchor (fingerId == 1)
        guard fingerId >= 3 || fingerId == 1 else { return }
        let size: CGFloat = fingerId == 1 ? 16 : 28
        let ring = UIView(frame: CGRect(x: x - size * 0.5, y: y - size * 0.5, width: size, height: size))
        ring.tag = EdgePanController.overlayTag
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = size * 0.5
        ring.layer.borderWidth = 2
        ring.layer.borderColor = (fingerId == 1 ? UIColor.cyan : UIColor.green).cgColor
        ring.backgroundColor = (fingerId == 1 ? UIColor.cyan : UIColor.green).withAlphaComponent(0.24)
        window.addSubview(ring)

        UIView.animate(withDuration: 0.18, animations: {
            ring.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
            ring.alpha = 0
        }, completion: { _ in
            ring.removeFromSuperview()
        })
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        guard let window = gesture.view else { return }
        activeScreenBounds = window.bounds.size
        if isEditMode { return }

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
            if isRightClickMoveHeld && true && isGameplayInputActive {
                updateRightClickJoystickVector()
            }
        case .ended, .cancelled:
            let nearEdge =
                currentVirtualCursor.x <= edgeZonePt + 16 ||
                currentVirtualCursor.x >= activeScreenBounds.width - (edgeZonePt + 16) ||
                currentVirtualCursor.y <= edgeZonePt + 16 ||
                currentVirtualCursor.y >= activeScreenBounds.height - (edgeZonePt + 16)

            if nearEdge && isGameplayInputActive {
                edgeGraceUntil = now + 2.5
            } else {
                hasLiveCursor = false
                if cameraPanMode == .rightDrag && isCameraPanning {
                    endRightDragCamera()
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
            guard let self = self, self.isGameplayInputActive else { return }
            if self.isCameraGripHeld && true {
                let sign: CGFloat = 1.0
                if self.cameraPanMode == .minimap {
                    self.advanceMinimapPan(
                        dxPct: (CGFloat(deltaX) / max(1, self.activeScreenBounds.width)) * 0.22 * sign,
                        dyPct: (CGFloat(-deltaY) / max(1, self.activeScreenBounds.height)) * 0.28 * sign
                    )
                } else {
                    self.injectRightDragDelta(dx: CGFloat(deltaX) * sign, dy: CGFloat(-deltaY) * sign)
                }
                return
            }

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
            guard let self = self, self.isGameplayInputActive else { return }
            if true {
                self.isCameraGripHeld = pressed
                if self.cameraPanMode == .rightDrag {
                    if pressed {
                        self.beginRightDragCamera()
                    } else {
                        self.endRightDragCamera()
                    }
                }
            }
            self.onMouseAuxButton?(-3, pressed)
        }

        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, self.isGameplayInputActive, true else { return }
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
                    guard let self = self, self.isGameplayInputActive else { return }
                    self.onMouseAuxButton?(-4, pressed)
                }
            }
            if aux.count > 1 {
                aux[1].pressedChangedHandler = { [weak self] _, _, pressed in
                    guard let self = self, self.isGameplayInputActive else { return }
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

    private func currentRightDragAnchor() -> CGPoint {
        let out = outputBoundsSize()
        return CGPoint(
            x: out.width * safeAnchorXPct,
            y: out.height * safeAnchorYPct
        )
    }

    @objc public func recenterCameraOnHero() {
        if isMinimapFingerHeld {
            touchBridge?.endTouch(fingerId: 1)
            isMinimapFingerHeld = false
        }
        minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)
        if isCameraPanning {
            endRightDragCamera()
        }
        smoothedVel = .zero
        onPanDirectionChanged?("F1: รีเซ็ตมุมกล้องกลับฮีโร่แล้ว")
    }

    private func advanceMinimapPan(dxPct: CGFloat, dyPct: CGFloat) {
        let padX: CGFloat = 0.004
        let padY: CGFloat = 0.004
        minimapCursorPct.x = min(max(minimapRectPct.minX + padX, minimapCursorPct.x + dxPct), minimapRectPct.maxX - padX)
        minimapCursorPct.y = min(max(minimapRectPct.minY + padY, minimapCursorPct.y + dyPct), minimapRectPct.maxY - padY)

        let out = outputBoundsSize()
        let px = Double(out.width * minimapCursorPct.x)
        let py = Double(out.height * minimapCursorPct.y)

        if !isMinimapFingerHeld {
            isMinimapFingerHeld = true
            isCameraPanning = true
            touchBridge?.beginTouch(fingerId: 1, x: px, y: py)
        } else {
            touchBridge?.moveTouch(fingerId: 1, x: px, y: py)
        }
    }

    @objc private func stepFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastStepTime > 0 ? min(max(CGFloat(now - lastStepTime), 1.0 / 120.0), 1.0 / 24.0) : (1.0 / 60.0)
        lastStepTime = now

        guard isGameplayInputActive, true, hasLiveCursor, !isCameraGripHeld else { return }

        if edgeGraceUntil > 0 && now > edgeGraceUntil {
            hasLiveCursor = false
            edgeGraceUntil = 0
            if cameraPanMode == .rightDrag && isCameraPanning {
                endRightDragCamera()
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

        let mag = hypot(targetVx, targetVy)
        if mag > 1.0 {
            targetVx /= mag
            targetVy /= mag
        }

        let alpha = min(1.0, max(0.18, smoothingFactor * dt * 60.0))
        smoothedVel.x += (targetVx - smoothedVel.x) * alpha
        smoothedVel.y += (targetVy - smoothedVel.y) * alpha
        if abs(smoothedVel.x) < 0.01 && targetVx == 0 { smoothedVel.x = 0 }
        if abs(smoothedVel.y) < 0.01 && targetVy == 0 { smoothedVel.y = 0 }

        if smoothedVel.x != 0 || smoothedVel.y != 0 {
            let dirX = targetVx < 0 ? "ซ้าย" : (targetVx > 0 ? "ขวา" : "")
            let dirY = targetVy < 0 ? "บน" : (targetVy > 0 ? "ล่าง" : "")
            if !dirX.isEmpty || !dirY.isEmpty {
                let tag = cameraPanMode == .minimap ? "MAP" : "R-DRAG"
                onPanDirectionChanged?("Edge Pan (\(tag)) -> \(dirY)\(dirX)")
            }

            if cameraPanMode == .minimap {
                // Smooth PC-like glide across the Top-Left Minimap (never triggers left-half hero walk!)
                let mapSpeedX = panSpeed * 0.042
                let mapSpeedY = panSpeed * 0.056
                advanceMinimapPan(dxPct: smoothedVel.x * mapSpeedX * dt, dyPct: smoothedVel.y * mapSpeedY * dt)
            } else {
                if isReanchoring { return }
                if !isCameraPanning {
                    beginRightDragCamera()
                }
                let ptsPerSec = panSpeed * 175.0
                let stepX = -smoothedVel.x * ptsPerSec * dt
                let stepY = -smoothedVel.y * ptsPerSec * dt
                injectRightDragDelta(dx: stepX, dy: stepY)
            }
        } else if cameraPanMode == .minimap {
            // Keep finger 1 held stationary on the minimap so camera STAYS locked like PC Dota 2!
            // Press F1 to lift finger 1 and snap back to hero.
            if isMinimapFingerHeld {
                onPanDirectionChanged?("Edge Pan (MAP): ล็อกมุมกล้องแล้ว (กด F1 กลับฮีโร่)")
            }
        } else if isCameraPanning {
            endRightDragCamera()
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

    private func beginRightDragCamera() {
        isCameraPanning = true
        activeDragOffset = .zero
        let anchor = currentRightDragAnchor()
        touchBridge?.beginTouch(fingerId: activePanFingerId, x: Double(anchor.x), y: Double(anchor.y))
    }

    private func injectRightDragDelta(dx: CGFloat, dy: CGFloat) {
        if isReanchoring { return }
        activeDragOffset.x += dx
        activeDragOffset.y += dy

        let out = outputBoundsSize()
        let anchor = currentRightDragAnchor()
        let proposedX = anchor.x + activeDragOffset.x
        let proposedY = anchor.y + activeDragOffset.y

        // Strictly stay inside Upper-Right terrain (x >= 56%) so left-half hero joystick is NEVER triggered
        let outOfSafeBox =
            proposedX < out.width * 0.56 ||
            proposedX > out.width * 0.86 ||
            proposedY < out.height * 0.18 ||
            proposedY > out.height * 0.56
        let dist = hypot(activeDragOffset.x, activeDragOffset.y)

        if dist >= maxDragRadiusPt || outOfSafeBox {
            let finishedFinger = activePanFingerId
            touchBridge?.endTouch(fingerId: finishedFinger)
            activeDragOffset = .zero
            isReanchoring = true
            activePanFingerId = (finishedFinger == 1) ? 9 : 1

            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24)) { [weak self] in
                guard let self = self else { return }
                self.isReanchoring = false
                if self.isCameraPanning && self.isGameplayInputActive && self.cameraPanMode == .rightDrag {
                    let nextAnchor = self.currentRightDragAnchor()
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

    private func endRightDragCamera() {
        isCameraPanning = false
        isReanchoring = false
        smoothedVel = .zero
        activeDragOffset = .zero
        touchBridge?.endTouch(fingerId: activePanFingerId)
    }

    private func currentJoystickPct() -> CGPoint {
        return joystickCenterPctProvider?() ?? CGPoint(x: defaultJoyXPct, y: defaultJoyYPct)
    }

    private func beginRightClickJoystick() {
        let out = outputBoundsSize()
        let joyPct = currentJoystickPct()
        touchBridge?.beginTouch(fingerId: 2, x: Double(out.width * joyPct.x), y: Double(out.height * joyPct.y))
    }

    private func updateRightClickJoystickVector() {
        let out = outputBoundsSize()
        let joyPct = currentJoystickPct()
        let heroCenter = CGPoint(x: activeScreenBounds.width * 0.5, y: activeScreenBounds.height * 0.5)
        let dx = currentVirtualCursor.x - heroCenter.x
        let dy = currentVirtualCursor.y - heroCenter.y
        let angle = atan2(dy, dx)
        let jx = out.width * joyPct.x
        let jy = out.height * joyPct.y
        let targetX = Double(jx + cos(angle) * joystickRadiusPt * 0.85)
        let targetY = Double(jy + sin(angle) * joystickRadiusPt * 0.85)
        touchBridge?.moveTouch(fingerId: 2, x: targetX, y: targetY)
    }
}
