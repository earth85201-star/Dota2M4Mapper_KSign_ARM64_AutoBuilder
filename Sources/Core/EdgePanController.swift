// EdgePanController.swift
// PC-Grade Mouse Edge Panning (Minimap Pan + Strict Right-Half Drag), Live Speed Controls,
// PC Aim-Cast Left-Click Capture Overlay, and Full In-Game Add/Edit/Delete HUD Calibrator
// Calibrated for iPad Air 11" (M4) 2360x1640 px (1180x820 pt @2x)

import UIKit
import GameController

@objc public protocol TouchSynthesizerBridge: AnyObject {
    @objc(beginTouch:x:y:) func beginTouch(fingerId: Int, x: Double, y: Double)
    @objc(moveTouch:x:y:) func moveTouch(fingerId: Int, x: Double, y: Double)
    @objc(endTouch:) func endTouch(fingerId: Int)
    @objc(cancelTouch:) func cancelTouch(fingerId: Int)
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

private final class AimCaptureView: UIView {
    var onLeftClickConfirm: ((CGPoint) -> Void)?
    var onRightClickCancel: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if #available(iOS 13.4, *) {
            if let mask = event?.buttonMask, mask.contains(.secondary) {
                onRightClickCancel?()
                return
            }
        }
        guard let t = touches.first else { return }
        let pt = t.location(in: self)
        onLeftClickConfirm?(pt)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

@objc public final class EdgePanController: NSObject, UIGestureRecognizerDelegate {
    public static let overlayTag: Int = 994200

    private static let panModeKey = "Dota2M4_CameraPanMode_v1"
    private static let panSpeedKey = "Dota2M4_PanSpeed_v1"
    private static let edgeZoneKey = "Dota2M4_EdgeZone_v1"
    private static let minimapRectKey = "Dota2M4_MinimapRect_v1"
    private static let cancelZoneKey = "Dota2M4_CancelZone_v1"

    private let defaultEdgeZonePt: CGFloat = 34
    private let defaultPanSpeed: CGFloat = 2.60

    @objc public var edgeZonePt: CGFloat = 34
    @objc public var panSpeed: CGFloat = 2.60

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

    // Red "Cancel Skill (X)" drag target for cancelling PC Aim-Cast without wasting cooldown
    private let defaultCancelZonePct = CGPoint(x: 0.910, y: 0.310)
    public private(set) var cancelZonePct = CGPoint(x: 0.910, y: 0.310)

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

    // Floating Toolbar & Overlays (all tagged overlayTag so RealTouchBridge skips them during hitTest)
    private var toolbarContainer: UIView?
    private var statusButton: UIButton?
    private var modeButton: UIButton?
    private var speedButton: UIButton?
    private var editButton: UIButton?
    private var actionButton: UIButton?

    private var speedPanelView: UIView?
    private var speedValueLabel: UILabel?
    private var speedSlider: UISlider?
    private var edgeZoneValueLabel: UILabel?
    private var edgeZoneSlider: UISlider?

    private var editOverlayView: UIView?
    private var keyModalView: UIView?
    private var modalCaptureBtn: UIButton?
    private var modalModeButtons: [BindingTriggerMode: UIButton] = [:]
    private var modalRangeLabel: UILabel?
    private var modalRangeSlider: UISlider?
    private var modalEditingId: String? = nil
    private var modalSelectedHid: Int = 8 // Default 'E'
    private var modalSelectedKeyName: String = "E"
    private var modalSelectedMode: BindingTriggerMode = .aimcast
    private var modalSelectedRange: CGFloat = 105

    private var aimCaptureView: AimCaptureView?
    private var aimBannerWrap: UIView?
    private var aimBannerLabel: UILabel?
    private var aimCalibrateBtn: UIButton?
    private var isCalibratingCancelZone = false
    private var aimCleanupWorkItem: DispatchWorkItem?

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
    public var onAddBinding: ((Int, String, BindingTriggerMode, CGFloat) -> Void)?
    public var onUpdateBindingMeta: ((String, Int, String, BindingTriggerMode, CGFloat) -> Void)?
    public var onDeleteBinding: ((String) -> Void)?
    public var onSaveBindings: (() -> Void)?
    public var onResetBindings: (() -> Void)?
    public var onRequestKeyCapture: ((@escaping (Int, String) -> Void) -> Void)?
    public var onCancelKeyCapture: (() -> Void)?

    // PC Aim-Cast hooks wired to KeymapEngine
    public var isAimingProvider: (() -> Bool)?
    public var onAimCursorMoved: ((CGPoint) -> Void)?
    public var onAimLeftClickConfirm: ((CGPoint) -> Void)?
    public var onAimCancel: (() -> Void)?

    public override init() {
        super.init()
        cameraPanModeRaw = UserDefaults.standard.integer(forKey: EdgePanController.panModeKey)
        let savedSpeed = UserDefaults.standard.double(forKey: EdgePanController.panSpeedKey)
        if savedSpeed >= 0.4 && savedSpeed <= 8.0 {
            panSpeed = CGFloat(savedSpeed)
        } else {
            panSpeed = defaultPanSpeed
        }
        let savedEdge = UserDefaults.standard.double(forKey: EdgePanController.edgeZoneKey)
        if savedEdge >= 10 && savedEdge <= 80 {
            edgeZonePt = CGFloat(savedEdge)
        } else {
            edgeZonePt = defaultEdgeZonePt
        }
        loadSavedZones()
    }

    private func loadSavedZones() {
        if let arr = UserDefaults.standard.array(forKey: EdgePanController.minimapRectKey) as? [Double], arr.count == 4 {
            minimapRectPct = CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
        } else {
            minimapRectPct = defaultMinimapRectPct
        }
        minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)

        if let cArr = UserDefaults.standard.array(forKey: EdgePanController.cancelZoneKey) as? [Double], cArr.count == 2 {
            cancelZonePct = CGPoint(x: cArr[0], y: cArr[1])
        } else {
            cancelZonePct = defaultCancelZonePct
        }
    }

    private func saveZones() {
        UserDefaults.standard.set(
            [Double(minimapRectPct.origin.x), Double(minimapRectPct.origin.y), Double(minimapRectPct.width), Double(minimapRectPct.height)],
            forKey: EdgePanController.minimapRectKey
        )
        UserDefaults.standard.set(
            [Double(cancelZonePct.x), Double(cancelZonePct.y)],
            forKey: EdgePanController.cancelZoneKey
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

    // MARK: - Compact 5-Control In-Game Top Bar
    private func installFloatingToolbar(in window: UIWindow) {
        if toolbarContainer != nil { return }

        let barW: CGFloat = 310
        let barH: CGFloat = 26
        let container = UIView(frame: CGRect(x: max(12, (window.bounds.width - barW) * 0.5), y: 6, width: barW, height: barH))
        container.tag = EdgePanController.overlayTag
        container.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.86)
        container.layer.cornerRadius = 7
        container.layer.borderWidth = 1
        container.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        container.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

        let onBtn = makeBarButton(frame: CGRect(x: 3, y: 2, width: 54, height: 22), title: "M4 ON", bg: UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.92))
        onBtn.addTarget(self, action: #selector(toggleEnabled), for: .touchUpInside)

        let modeTitle = cameraPanMode == .minimap ? "MAP" : "R-DRAG"
        let modeBg = cameraPanMode == .minimap
            ? UIColor(red: 0.14, green: 0.45, blue: 0.82, alpha: 0.92)
            : UIColor(red: 0.46, green: 0.28, blue: 0.78, alpha: 0.92)
        let mBtn = makeBarButton(frame: CGRect(x: 60, y: 2, width: 58, height: 22), title: modeTitle, bg: modeBg)
        mBtn.addTarget(self, action: #selector(toggleCameraMode), for: .touchUpInside)

        let spdTitle = String(format: "%.1fx", Double(panSpeed))
        let sBtn = makeBarButton(frame: CGRect(x: 121, y: 2, width: 58, height: 22), title: spdTitle, bg: UIColor(red: 0.08, green: 0.52, blue: 0.58, alpha: 0.92))
        sBtn.addTarget(self, action: #selector(toggleSpeedPanel), for: .touchUpInside)

        let eBtn = makeBarButton(frame: CGRect(x: 182, y: 2, width: 58, height: 22), title: "EDIT", bg: UIColor(red: 0.82, green: 0.55, blue: 0.10, alpha: 0.92))
        eBtn.addTarget(self, action: #selector(toggleEditMode), for: .touchUpInside)

        let aBtn = makeBarButton(frame: CGRect(x: 243, y: 2, width: 64, height: 22), title: "F1", bg: UIColor(white: 0.22, alpha: 0.92))
        aBtn.addTarget(self, action: #selector(handleActionButton), for: .touchUpInside)

        container.addSubview(onBtn)
        container.addSubview(mBtn)
        container.addSubview(sBtn)
        container.addSubview(eBtn)
        container.addSubview(aBtn)
        window.addSubview(container)

        self.toolbarContainer = container
        self.statusButton = onBtn
        self.modeButton = mBtn
        self.speedButton = sBtn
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
            onAimCancel?()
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

    // MARK: - Live In-Game Camera Speed & Edge Zone Popover
    @objc private func toggleSpeedPanel() {
        if let existing = speedPanelView {
            existing.removeFromSuperview()
            speedPanelView = nil
            return
        }
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }

        let pw: CGFloat = 292
        let ph: CGFloat = 124
        let panel = UIView(frame: CGRect(x: max(12, (window.bounds.width - pw) * 0.5), y: 38, width: pw, height: ph))
        panel.tag = EdgePanController.overlayTag
        panel.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 0.94)
        panel.layer.cornerRadius = 10
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor(red: 0.20, green: 0.72, blue: 0.85, alpha: 0.55).cgColor
        panel.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

        let spdLbl = UILabel(frame: CGRect(x: 12, y: 10, width: 196, height: 18))
        spdLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        spdLbl.textColor = .white
        spdLbl.text = String(format: "ความไวเลื่อนจอ: %.1fx", Double(panSpeed))
        panel.addSubview(spdLbl)
        self.speedValueLabel = spdLbl

        let minusBtn = makeBarButton(frame: CGRect(x: 214, y: 8, width: 30, height: 22), title: "-", bg: UIColor(white: 0.24, alpha: 0.95))
        minusBtn.addTarget(self, action: #selector(decreaseSpeed), for: .touchUpInside)
        panel.addSubview(minusBtn)

        let plusBtn = makeBarButton(frame: CGRect(x: 248, y: 8, width: 30, height: 22), title: "+", bg: UIColor(red: 0.08, green: 0.52, blue: 0.58, alpha: 0.95))
        plusBtn.addTarget(self, action: #selector(increaseSpeed), for: .touchUpInside)
        panel.addSubview(plusBtn)

        let sSlider = UISlider(frame: CGRect(x: 12, y: 34, width: pw - 24, height: 24))
        sSlider.minimumValue = 0.5
        sSlider.maximumValue = 6.0
        sSlider.value = Float(panSpeed)
        sSlider.minimumTrackTintColor = UIColor(red: 0.18, green: 0.75, blue: 0.85, alpha: 1.0)
        sSlider.addTarget(self, action: #selector(speedSliderChanged(_:)), for: .valueChanged)
        panel.addSubview(sSlider)
        self.speedSlider = sSlider

        let edgeLbl = UILabel(frame: CGRect(x: 12, y: 66, width: pw - 24, height: 18))
        edgeLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        edgeLbl.textColor = UIColor(white: 0.85, alpha: 1.0)
        edgeLbl.text = "ระยะขอบจอ (Edge Zone): \(Int(edgeZonePt)) pt"
        panel.addSubview(edgeLbl)
        self.edgeZoneValueLabel = edgeLbl

        let eSlider = UISlider(frame: CGRect(x: 12, y: 88, width: pw - 24, height: 24))
        eSlider.minimumValue = 12
        eSlider.maximumValue = 64
        eSlider.value = Float(edgeZonePt)
        eSlider.minimumTrackTintColor = UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 1.0)
        eSlider.addTarget(self, action: #selector(edgeZoneSliderChanged(_:)), for: .valueChanged)
        panel.addSubview(eSlider)
        self.edgeZoneSlider = eSlider

        window.addSubview(panel)
        self.speedPanelView = panel
    }

    private func applyPanSpeed(_ value: CGFloat) {
        let clamped = min(max(0.5, (value * 10).rounded() / 10.0), 6.0)
        panSpeed = clamped
        UserDefaults.standard.set(Double(clamped), forKey: EdgePanController.panSpeedKey)
        let txt = String(format: "%.1fx", Double(clamped))
        speedButton?.setTitle(txt, for: .normal)
        speedValueLabel?.text = "ความไวเลื่อนจอ: \(txt)"
        speedSlider?.value = Float(clamped)
    }

    @objc private func decreaseSpeed() {
        applyPanSpeed(panSpeed - 0.2)
    }

    @objc private func increaseSpeed() {
        applyPanSpeed(panSpeed + 0.2)
    }

    @objc private func speedSliderChanged(_ sender: UISlider) {
        applyPanSpeed(CGFloat(sender.value))
    }

    @objc private func edgeZoneSliderChanged(_ sender: UISlider) {
        let val = CGFloat(Int(sender.value.rounded()))
        edgeZonePt = min(max(12, val), 64)
        UserDefaults.standard.set(Double(edgeZonePt), forKey: EdgePanController.edgeZoneKey)
        edgeZoneValueLabel?.text = "ระยะขอบจอ (Edge Zone): \(Int(edgeZonePt)) pt"
    }

    // MARK: - Top Bar Right Action Button (F1 in gameplay / + ADD in edit mode)
    @objc private func handleActionButton() {
        if isEditMode {
            openKeyModal(editing: nil)
        } else {
            recenterCameraOnHero()
        }
    }

    @objc private func handleResetAllInEdit() {
        closeKeyModal()
        minimapRectPct = defaultMinimapRectPct
        minimapCursorPct = CGPoint(x: minimapRectPct.midX, y: minimapRectPct.midY)
        cancelZonePct = defaultCancelZonePct
        UserDefaults.standard.removeObject(forKey: EdgePanController.minimapRectKey)
        UserDefaults.standard.removeObject(forKey: EdgePanController.cancelZoneKey)
        applyPanSpeed(defaultPanSpeed)
        edgeZonePt = defaultEdgeZonePt
        UserDefaults.standard.removeObject(forKey: EdgePanController.edgeZoneKey)
        onResetBindings?()
        rebuildEditOverlay()
    }

    // MARK: - Live In-Game EDIT Overlay (Drag + Tap to Edit + Add New Buttons)
    @objc private func toggleEditMode() {
        if isEditMode {
            closeKeyModal()
            isEditMode = false
            saveZones()
            onSaveBindings?()
            editOverlayView?.removeFromSuperview()
            editOverlayView = nil
            editButton?.setTitle("EDIT", for: .normal)
            editButton?.backgroundColor = UIColor(red: 0.82, green: 0.55, blue: 0.10, alpha: 0.92)
            actionButton?.setTitle("F1", for: .normal)
            actionButton?.backgroundColor = UIColor(white: 0.22, alpha: 0.92)
        } else {
            speedPanelView?.removeFromSuperview()
            speedPanelView = nil
            onAimCancel?()
            recenterCameraOnHero()
            isEditMode = true
            editButton?.setTitle("SAVE", for: .normal)
            editButton?.backgroundColor = UIColor(red: 0.13, green: 0.65, blue: 0.32, alpha: 0.96)
            actionButton?.setTitle("+ ADD", for: .normal)
            actionButton?.backgroundColor = UIColor(red: 0.10, green: 0.58, blue: 0.36, alpha: 0.96)
            rebuildEditOverlay()
        }
    }

    private func rebuildEditOverlay() {
        editOverlayView?.removeFromSuperview()
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }
        activeScreenBounds = window.bounds.size

        let overlay = UIView(frame: window.bounds)
        overlay.tag = EdgePanController.overlayTag
        overlay.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Hint bar + RST button
        let barW = min(620, window.bounds.width - 28)
        let hintWrap = UIView(frame: CGRect(x: max(14, (window.bounds.width - barW) * 0.5), y: 38, width: barW, height: 28))
        hintWrap.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        hintWrap.layer.cornerRadius = 7

        let hint = UILabel(frame: CGRect(x: 10, y: 0, width: barW - 76, height: 28))
        hint.text = "ลากปุ่มให้ตรงไอคอน • แตะปุ่มเพื่อเปลี่ยนคีย์/โหมด AIM • กด + ADD เพิ่มปุ่มใหม่"
        hint.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        hint.textColor = .white
        hint.adjustsFontSizeToFitWidth = true
        hint.minimumScaleFactor = 0.75
        hintWrap.addSubview(hint)

        let rstBtn = makeBarButton(frame: CGRect(x: barW - 60, y: 3, width: 54, height: 22), title: "RESET", bg: UIColor(red: 0.68, green: 0.18, blue: 0.18, alpha: 0.95))
        rstBtn.addTarget(self, action: #selector(handleResetAllInEdit), for: .touchUpInside)
        hintWrap.addSubview(rstBtn)
        overlay.addSubview(hintWrap)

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

        // Draggable Red CANCEL X Target (for PC Aim-Cast skill cancellation)
        let cancelSize: CGFloat = 54
        let cxCancel = window.bounds.width * cancelZonePct.x
        let cyCancel = window.bounds.height * cancelZonePct.y
        let cancelCircle = UIView(frame: CGRect(x: cxCancel - cancelSize * 0.5, y: cyCancel - cancelSize * 0.5, width: cancelSize, height: cancelSize))
        cancelCircle.backgroundColor = UIColor(red: 0.92, green: 0.16, blue: 0.16, alpha: 0.32)
        cancelCircle.layer.cornerRadius = cancelSize * 0.5
        cancelCircle.layer.borderWidth = 2
        cancelCircle.layer.borderColor = UIColor(red: 1.0, green: 0.35, blue: 0.30, alpha: 0.95).cgColor
        let cancelLbl = UILabel(frame: CGRect(x: 2, y: 12, width: cancelSize - 4, height: 30))
        cancelLbl.text = "CANCEL\nX"
        cancelLbl.numberOfLines = 2
        cancelLbl.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .bold)
        cancelLbl.textColor = .white
        cancelLbl.textAlignment = .center
        cancelLbl.isUserInteractionEnabled = false
        cancelCircle.addSubview(cancelLbl)
        let cancelPan = UIPanGestureRecognizer(target: self, action: #selector(handleCancelZonePan(_:)))
        cancelCircle.addGestureRecognizer(cancelPan)
        overlay.addSubview(cancelCircle)

        // Draggable + Tappable Keybind Handles
        let items = bindingsProvider?() ?? []
        for item in items {
            let diameter = max(38, min(116, item.radiusPt * 2.0))
            let cx = window.bounds.width * item.xPct
            let cy = window.bounds.height * item.yPct

            let handle = KeyHandleView(
                bindingId: item.id,
                frame: CGRect(x: cx - diameter * 0.5, y: cy - diameter * 0.5, width: diameter, height: diameter)
            )
            let isJoy = item.mode == .joystick
            let isAim = item.mode == .aimcast
            if isJoy {
                handle.backgroundColor = UIColor(red: 0.13, green: 0.75, blue: 0.37, alpha: 0.28)
                handle.layer.borderColor = UIColor(red: 0.20, green: 0.92, blue: 0.45, alpha: 0.95).cgColor
            } else if isAim {
                handle.backgroundColor = UIColor(red: 0.14, green: 0.60, blue: 0.95, alpha: 0.32)
                handle.layer.borderColor = UIColor(red: 0.35, green: 0.82, blue: 1.0, alpha: 0.98).cgColor
            } else {
                handle.backgroundColor = UIColor(red: 0.90, green: 0.32, blue: 0.27, alpha: 0.30)
                handle.layer.borderColor = UIColor(red: 1.0, green: 0.48, blue: 0.40, alpha: 0.95).cgColor
            }
            handle.layer.cornerRadius = diameter * 0.5
            handle.layer.borderWidth = 2

            let dot = UIView(frame: CGRect(x: diameter * 0.5 - 2.5, y: diameter * 0.5 - 2.5, width: 5, height: 5))
            dot.backgroundColor = .white
            dot.layer.cornerRadius = 2.5
            dot.isUserInteractionEnabled = false
            handle.addSubview(dot)

            let lbl = UILabel(frame: CGRect(x: 2, y: diameter * 0.5 - 17, width: diameter - 4, height: 14))
            lbl.text = item.keyName
            lbl.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
            lbl.textColor = .white
            lbl.textAlignment = .center
            lbl.adjustsFontSizeToFitWidth = true
            lbl.minimumScaleFactor = 0.65
            lbl.isUserInteractionEnabled = false
            handle.addSubview(lbl)

            if item.mode == .aimcast || item.mode == .quickcast || item.mode == .hold {
                let tagLbl = UILabel(frame: CGRect(x: 2, y: diameter * 0.5 + 4, width: diameter - 4, height: 11))
                tagLbl.text = item.mode == .aimcast ? "AIM" : (item.mode == .quickcast ? "QCK" : "HLD")
                tagLbl.font = UIFont.monospacedSystemFont(ofSize: 8.5, weight: .bold)
                tagLbl.textColor = item.mode == .aimcast ? UIColor(red: 0.72, green: 0.94, blue: 1.0, alpha: 1.0) : UIColor(white: 0.9, alpha: 0.85)
                tagLbl.textAlignment = .center
                tagLbl.isUserInteractionEnabled = false
                handle.addSubview(tagLbl)
            }

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleKeyHandlePan(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleKeyHandleTap(_:)))
            tap.require(toFail: pan)
            handle.addGestureRecognizer(pan)
            handle.addGestureRecognizer(tap)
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

    @objc private func handleKeyHandleTap(_ gesture: UITapGestureRecognizer) {
        guard let handle = gesture.view as? KeyHandleView else { return }
        if let item = (bindingsProvider?() ?? []).first(where: { $0.id == handle.bindingId }) {
            openKeyModal(editing: item)
        }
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

    @objc private func handleCancelZonePan(_ gesture: UIPanGestureRecognizer) {
        guard let circle = gesture.view, let superview = circle.superview else { return }
        let delta = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)

        let w = max(1, superview.bounds.width)
        let h = max(1, superview.bounds.height)
        let nx = min(max(16, circle.center.x + delta.x), w - 16)
        let ny = min(max(16, circle.center.y + delta.y), h - 16)
        circle.center = CGPoint(x: nx, y: ny)
        cancelZonePct = CGPoint(x: nx / w, y: ny / h)
    }

    // MARK: - In-Game Add / Edit / Delete Keybinding Modal
    private func openKeyModal(editing: KeyBinding?) {
        closeKeyModal()
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }

        modalEditingId = editing?.id
        modalSelectedHid = editing?.hidUsage ?? 8 // 'E'
        modalSelectedKeyName = editing?.keyName ?? "E"
        modalSelectedMode = editing?.mode ?? .aimcast
        modalSelectedRange = max(55, editing?.aimRangePt ?? 105)

        let mw: CGFloat = 356
        let mh: CGFloat = 278
        let card = UIView(frame: CGRect(
            x: max(12, (window.bounds.width - mw) * 0.5),
            y: max(46, (window.bounds.height - mh) * 0.5),
            width: mw,
            height: mh
        ))
        card.tag = EdgePanController.overlayTag
        card.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 0.97)
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 1.5
        card.layer.borderColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 0.55).cgColor

        let titleLbl = UILabel(frame: CGRect(x: 14, y: 10, width: mw - 28, height: 22))
        titleLbl.text = editing == nil ? "เพิ่มปุ่ม Keymapping ใหม่ในเกม" : "แก้ไขปุ่ม: \(editing!.label)"
        titleLbl.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLbl.textColor = .white
        card.addSubview(titleLbl)

        // Physical keyboard capture button
        let capBtn = UIButton(type: .system)
        capBtn.frame = CGRect(x: 14, y: 40, width: mw - 28, height: 34)
        capBtn.setTitle("ปุ่มที่เลือก: [ \(modalSelectedKeyName) ]  (แตะแล้วกดคีย์บอร์ด)", for: .normal)
        capBtn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        capBtn.setTitleColor(.white, for: .normal)
        capBtn.backgroundColor = UIColor(red: 0.14, green: 0.18, blue: 0.26, alpha: 1.0)
        capBtn.layer.cornerRadius = 7
        capBtn.layer.borderWidth = 1
        capBtn.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        capBtn.addTarget(self, action: #selector(startModalKeyCapture), for: .touchUpInside)
        card.addSubview(capBtn)
        self.modalCaptureBtn = capBtn

        // Quick preset key chips
        let presets: [(String, Int)] = [("E", 8), ("D", 7), ("F", 9), ("Z", 29), ("X", 27), ("V", 25), ("M4", -4), ("M5", -5)]
        let chipW: CGFloat = 38
        for (idx, pair) in presets.enumerated() {
            let chip = UIButton(type: .system)
            chip.frame = CGRect(x: 14 + CGFloat(idx) * (chipW + 3.5), y: 80, width: chipW, height: 24)
            chip.setTitle(pair.0, for: .normal)
            chip.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
            chip.setTitleColor(.white, for: .normal)
            chip.backgroundColor = UIColor(white: 0.18, alpha: 0.95)
            chip.layer.cornerRadius = 5
            chip.tag = pair.1 + 1000
            chip.addTarget(self, action: #selector(presetChipTapped(_:)), for: .touchUpInside)
            card.addSubview(chip)
        }

        // Mode picker label
        let modeLbl = UILabel(frame: CGRect(x: 14, y: 112, width: mw - 28, height: 16))
        modeLbl.text = "รูปแบบปุ่ม (AIM = กด 1 ครั้งเล็งตามเมาส์ + คลิกซ้ายปล่อย):"
        modeLbl.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        modeLbl.textColor = UIColor(white: 0.78, alpha: 1.0)
        card.addSubview(modeLbl)

        modalModeButtons.removeAll()
        let modes: [(BindingTriggerMode, String)] = [
            (.tap, "TAP"),
            (.aimcast, "AIM (PC)"),
            (.quickcast, "QUICK"),
            (.hold, "HOLD")
        ]
        let btnW = (mw - 28 - 18) / 4.0
        for (idx, m) in modes.enumerated() {
            let b = UIButton(type: .system)
            b.frame = CGRect(x: 14 + CGFloat(idx) * (btnW + 6), y: 132, width: btnW, height: 30)
            b.setTitle(m.1, for: .normal)
            b.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
            b.setTitleColor(.white, for: .normal)
            b.layer.cornerRadius = 6
            b.tag = idx
            b.addTarget(self, action: #selector(modalModeTapped(_:)), for: .touchUpInside)
            card.addSubview(b)
            modalModeButtons[m.0] = b
        }
        refreshModalModeButtons()

        // Aim Range Slider
        let rLbl = UILabel(frame: CGRect(x: 14, y: 170, width: mw - 28, height: 18))
        rLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        rLbl.textColor = UIColor(red: 0.55, green: 0.88, blue: 1.0, alpha: 1.0)
        rLbl.text = "ระยะลากเล็งสกิล (Aim Range): \(Int(modalSelectedRange)) pt"
        card.addSubview(rLbl)
        self.modalRangeLabel = rLbl

        let rSlider = UISlider(frame: CGRect(x: 14, y: 192, width: mw - 28, height: 24))
        rSlider.minimumValue = 55
        rSlider.maximumValue = 165
        rSlider.value = Float(modalSelectedRange)
        rSlider.minimumTrackTintColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 1.0)
        rSlider.addTarget(self, action: #selector(modalRangeChanged(_:)), for: .valueChanged)
        card.addSubview(rSlider)
        self.modalRangeSlider = rSlider

        // Bottom Buttons
        let cancelBtn = makeBarButton(frame: CGRect(x: 14, y: mh - 42, width: 84, height: 30), title: "ยกเลิก", bg: UIColor(white: 0.24, alpha: 0.95))
        cancelBtn.addTarget(self, action: #selector(cancelKeyModalTapped), for: .touchUpInside)
        card.addSubview(cancelBtn)

        if editing != nil {
            let delBtn = makeBarButton(frame: CGRect(x: 106, y: mh - 42, width: 96, height: 30), title: "ลบปุ่มนี้", bg: UIColor(red: 0.72, green: 0.16, blue: 0.16, alpha: 0.95))
            delBtn.addTarget(self, action: #selector(deleteKeyModalTapped), for: .touchUpInside)
            card.addSubview(delBtn)
        }

        let confirmBtn = makeBarButton(
            frame: CGRect(x: mw - 140, y: mh - 42, width: 126, height: 30),
            title: editing == nil ? "เพิ่มปุ่มเลย" : "บันทึกปุ่ม",
            bg: UIColor(red: 0.12, green: 0.64, blue: 0.34, alpha: 0.98)
        )
        confirmBtn.addTarget(self, action: #selector(confirmKeyModalTapped), for: .touchUpInside)
        card.addSubview(confirmBtn)

        window.addSubview(card)
        self.keyModalView = card
    }

    private func closeKeyModal() {
        onCancelKeyCapture?()
        keyModalView?.removeFromSuperview()
        keyModalView = nil
        modalCaptureBtn = nil
        modalRangeLabel = nil
        modalRangeSlider = nil
        modalModeButtons.removeAll()
    }

    private func refreshModalModeButtons() {
        for (mode, btn) in modalModeButtons {
            let active = (mode == modalSelectedMode)
            if active {
                btn.backgroundColor = mode == .aimcast
                    ? UIColor(red: 0.12, green: 0.56, blue: 0.92, alpha: 0.98)
                    : UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.98)
                btn.layer.borderWidth = 1.5
                btn.layer.borderColor = UIColor.white.cgColor
            } else {
                btn.backgroundColor = UIColor(white: 0.18, alpha: 0.92)
                btn.layer.borderWidth = 0
            }
        }
    }

    @objc private func startModalKeyCapture() {
        modalCaptureBtn?.setTitle("กำลังรอรับปุ่มจากคีย์บอร์ด... กดเลย!", for: .normal)
        modalCaptureBtn?.backgroundColor = UIColor(red: 0.82, green: 0.22, blue: 0.18, alpha: 0.96)
        onRequestKeyCapture? { [weak self] hid, name in
            guard let self = self else { return }
            self.modalSelectedHid = hid
            self.modalSelectedKeyName = name
            self.modalCaptureBtn?.setTitle("ปุ่มที่เลือก: [ \(name) ]  (แตะเพื่อเปลี่ยน)", for: .normal)
            self.modalCaptureBtn?.backgroundColor = UIColor(red: 0.14, green: 0.18, blue: 0.26, alpha: 1.0)
        }
    }

    @objc private func presetChipTapped(_ sender: UIButton) {
        onCancelKeyCapture?()
        let hid = sender.tag - 1000
        let name = sender.title(for: .normal) ?? "E"
        modalSelectedHid = hid
        modalSelectedKeyName = name
        modalCaptureBtn?.setTitle("ปุ่มที่เลือก: [ \(name) ]  (แตะแล้วกดคีย์บอร์ด)", for: .normal)
        modalCaptureBtn?.backgroundColor = UIColor(red: 0.14, green: 0.18, blue: 0.26, alpha: 1.0)
    }

    @objc private func modalModeTapped(_ sender: UIButton) {
        let order: [BindingTriggerMode] = [.tap, .aimcast, .quickcast, .hold]
        if sender.tag >= 0 && sender.tag < order.count {
            modalSelectedMode = order[sender.tag]
            refreshModalModeButtons()
        }
    }

    @objc private func modalRangeChanged(_ sender: UISlider) {
        modalSelectedRange = CGFloat(Int(sender.value.rounded()))
        modalRangeLabel?.text = "ระยะลากเล็งสกิล (Aim Range): \(Int(modalSelectedRange)) pt"
    }

    @objc private func cancelKeyModalTapped() {
        closeKeyModal()
    }

    @objc private func deleteKeyModalTapped() {
        if let id = modalEditingId {
            onDeleteBinding?(id)
        }
        closeKeyModal()
        rebuildEditOverlay()
    }

    @objc private func confirmKeyModalTapped() {
        if let id = modalEditingId {
            onUpdateBindingMeta?(id, modalSelectedHid, modalSelectedKeyName, modalSelectedMode, modalSelectedRange)
        } else {
            onAddBinding?(modalSelectedHid, modalSelectedKeyName, modalSelectedMode, modalSelectedRange)
        }
        closeKeyModal()
        rebuildEditOverlay()
    }

    // MARK: - PC Aim-Cast Transparent Left-Click Capture Overlay & Live Cancel-X Calibrator
    public func setAimingUI(activeBinding: KeyBinding?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.aimCleanupWorkItem?.cancel()
            self.aimCleanupWorkItem = nil

            guard let binding = activeBinding else {
                self.isCalibratingCancelZone = false
                self.aimBannerWrap?.removeFromSuperview()
                self.aimBannerWrap = nil
                self.aimBannerLabel = nil
                self.aimCalibrateBtn = nil

                // Keep AimCaptureView alive for 95ms so Left-Click / Right-Click release never leaks into the game!
                let work = DispatchWorkItem { [weak self] in
                    self?.aimCaptureView?.removeFromSuperview()
                    self?.aimCaptureView = nil
                }
                self.aimCleanupWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(95), execute: work)
                return
            }

            guard let window = self.attachedWindow ?? EdgePanController.findGameWindow() else { return }
            self.activeScreenBounds = window.bounds.size
            self.isCalibratingCancelZone = false

            if self.aimCaptureView == nil {
                let capture = AimCaptureView(frame: window.bounds)
                capture.tag = EdgePanController.overlayTag
                capture.backgroundColor = .clear
                capture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                capture.onLeftClickConfirm = { [weak self] pt in
                    guard let self = self else { return }
                    self.currentVirtualCursor = pt
                    if self.isCalibratingCancelZone {
                        self.completeCancelZoneCalibration(at: pt)
                        return
                    }
                    self.onAimLeftClickConfirm?(pt)
                }
                capture.onRightClickCancel = { [weak self] in
                    guard let self = self else { return }
                    self.isCalibratingCancelZone = false
                    self.onAimCancel?()
                }
                if let toolbar = self.toolbarContainer {
                    window.insertSubview(capture, belowSubview: toolbar)
                } else {
                    window.addSubview(capture)
                }
                self.aimCaptureView = capture
            }

            self.aimBannerWrap?.removeFromSuperview()
            let bw = min(548, window.bounds.width - 28)
            let wrap = UIView(frame: CGRect(x: max(14, (window.bounds.width - bw) * 0.5), y: 38, width: bw, height: 28))
            wrap.tag = EdgePanController.overlayTag
            wrap.backgroundColor = UIColor(red: 0.04, green: 0.16, blue: 0.28, alpha: 0.92)
            wrap.layer.cornerRadius = 7
            wrap.layer.borderWidth = 1
            wrap.layer.borderColor = UIColor(red: 0.25, green: 0.76, blue: 1.0, alpha: 0.90).cgColor

            let banner = UILabel(frame: CGRect(x: 10, y: 0, width: bw - 94, height: 28))
            banner.text = "AIM: [ \(binding.keyName) ] · คลิกซ้าย=ปล่อย · กดซ้ำ/คลิกขวา/Esc=ยกเลิก"
            banner.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
            banner.textColor = UIColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 1.0)
            banner.adjustsFontSizeToFitWidth = true
            banner.minimumScaleFactor = 0.72
            wrap.addSubview(banner)

            let calBtn = makeBarButton(
                frame: CGRect(x: bw - 80, y: 3, width: 74, height: 22),
                title: "ตั้งจุด X",
                bg: UIColor(red: 0.86, green: 0.16, blue: 0.18, alpha: 0.96)
            )
            calBtn.addTarget(self, action: #selector(startCancelZoneCalibration), for: .touchUpInside)
            wrap.addSubview(calBtn)

            window.addSubview(wrap)
            self.aimBannerWrap = wrap
            self.aimBannerLabel = banner
            self.aimCalibrateBtn = calBtn
        }
    }

    @objc private func startCancelZoneCalibration() {
        isCalibratingCancelZone.toggle()
        if isCalibratingCancelZone {
            aimBannerWrap?.backgroundColor = UIColor(red: 0.48, green: 0.20, blue: 0.02, alpha: 0.95)
            aimBannerWrap?.layer.borderColor = UIColor(red: 1.0, green: 0.68, blue: 0.18, alpha: 1.0).cgColor
            aimBannerLabel?.text = "แตะหรือคลิกลงบนปุ่มกากบาทยกเลิก (X) สีแดงของเกมตอนนี้เลย!"
            aimCalibrateBtn?.setTitle("กลับ", for: .normal)
            aimCalibrateBtn?.backgroundColor = UIColor(white: 0.28, alpha: 0.95)
        } else {
            aimBannerWrap?.backgroundColor = UIColor(red: 0.04, green: 0.16, blue: 0.28, alpha: 0.92)
            aimBannerWrap?.layer.borderColor = UIColor(red: 0.25, green: 0.76, blue: 1.0, alpha: 0.90).cgColor
            aimBannerLabel?.text = "โหมดเล็งสกิล · คลิกซ้าย=ปล่อย · กดซ้ำ/คลิกขวา/Esc=ยกเลิก"
            aimCalibrateBtn?.setTitle("ตั้งจุด X", for: .normal)
            aimCalibrateBtn?.backgroundColor = UIColor(red: 0.86, green: 0.16, blue: 0.18, alpha: 0.96)
        }
    }

    private func completeCancelZoneCalibration(at pt: CGPoint) {
        isCalibratingCancelZone = false
        let bounds = (attachedWindow ?? EdgePanController.findGameWindow())?.bounds.size ?? activeScreenBounds
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        cancelZonePct = CGPoint(
            x: min(max(0.02, pt.x / w), 0.98),
            y: min(max(0.02, pt.y / h), 0.98)
        )
        saveZones()
        onAimCancel?()
    }

    private func isPointOverOverlayUI(_ pt: CGPoint) -> Bool {
        if let tb = toolbarContainer, !tb.isHidden, tb.frame.insetBy(dx: -4, dy: -4).contains(pt) {
            return true
        }
        if let banner = aimBannerWrap, !banner.isHidden, banner.frame.insetBy(dx: -4, dy: -4).contains(pt) {
            return true
        }
        if let sp = speedPanelView, !sp.isHidden, sp.frame.insetBy(dx: -4, dy: -4).contains(pt) {
            return true
        }
        return false
    }

    // MARK: - Live Visual Tap Ripple Feedback
    @objc private func handleTouchRipple(_ note: Notification) {
        guard showFloatingToggle, !isEditMode else { return }
        guard let window = attachedWindow ?? EdgePanController.findGameWindow(),
              let info = note.userInfo,
              let fingerId = info["fingerId"] as? Int,
              let x = info["x"] as? CGFloat,
              let y = info["y"] as? CGFloat else { return }

        guard fingerId >= 3 || fingerId == 1 else { return }
        let isCancel = (fingerId == 99)
        let size: CGFloat = isCancel ? 40 : (fingerId == 1 ? 16 : 28)
        let ring = UIView(frame: CGRect(x: x - size * 0.5, y: y - size * 0.5, width: size, height: size))
        ring.tag = EdgePanController.overlayTag
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = size * 0.5
        ring.layer.borderWidth = isCancel ? 2.5 : 2
        let color: UIColor = isCancel
            ? UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0)
            : (fingerId == 1 ? .cyan : (fingerId == 8 ? UIColor(red: 0.25, green: 0.78, blue: 1.0, alpha: 1.0) : .green))
        ring.layer.borderColor = color.cgColor
        ring.backgroundColor = color.withAlphaComponent(isCancel ? 0.32 : 0.24)
        window.addSubview(ring)

        UIView.animate(withDuration: isCancel ? 0.34 : 0.18, animations: {
            ring.transform = CGAffineTransform(scaleX: 1.38, y: 1.38)
            ring.alpha = 0
        }, completion: { _ in
            ring.removeFromSuperview()
        })
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    // MARK: - Mouse Hover & GCMouse Handling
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

            if isGameplayInputActive && !isCalibratingCancelZone && (isAimingProvider?() ?? false) {
                onAimCursorMoved?(currentVirtualCursor)
            }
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

                let nextPt = self.currentVirtualCursor
                DispatchQueue.main.async {
                    if !self.isCalibratingCancelZone && (self.isAimingProvider?() ?? false) {
                        self.onAimCursorMoved?(nextPt)
                    }
                    if self.isRightClickMoveHeld && true {
                        self.updateRightClickJoystickVector()
                    }
                }
            }
        }

        // Left-Click confirms & casts active PC Aim-Cast skill (or finishes Cancel-X calibration)!
        input.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            guard let self = self, pressed else { return }
            DispatchQueue.main.async {
                guard self.isGameplayInputActive else { return }
                let pt = self.currentVirtualCursor
                if self.isPointOverOverlayUI(pt) { return }
                if self.isCalibratingCancelZone {
                    self.completeCancelZoneCalibration(at: pt)
                    return
                }
                if self.isAimingProvider?() ?? false {
                    self.onAimLeftClickConfirm?(pt)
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
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard self.isGameplayInputActive else { return }
                // PC Dota 2 behavior: Right-Click while aiming cancels the skill cleanly!
                if pressed && (self.isAimingProvider?() ?? false) {
                    self.isCalibratingCancelZone = false
                    self.onAimCancel?()
                    return
                }
                guard true else { return }
                if pressed {
                    self.isRightClickMoveHeld = true
                    self.beginRightClickJoystick()
                    self.updateRightClickJoystickVector()
                } else if self.isRightClickMoveHeld {
                    self.isRightClickMoveHeld = false
                    self.touchBridge?.endTouch(fingerId: 2)
                }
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
