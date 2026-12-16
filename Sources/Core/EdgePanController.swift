// EdgePanController.swift
// PC-Grade Mouse Edge Panning (Minimap Pan + Strict Right-Half Drag), 1-Click Walk-to-Point,
// Anti-Minimap-Ping Guard, Live Speed Controls, PC Aim-Cast, Resizable Buttons, and In-Game Google Authenticator QR + 2FA Gate
// Universal iPhone & iPad Auto-Scaler (iOS 15.0+)

import UIKit
import CoreImage
import GameController
import CommonCrypto
import Security

// MARK: - RFC 6238 Google Authenticator TOTP One-Time Activation Manager (with Native Offline QR Generator)
public final class TOTPAuthManager {
    public static let shared = TOTPAuthManager()

    public let isRequired: Bool = true
    public let accountEmail: String = "earth85201@gmail.com"
    public let issuerName: String = "Dota2M4KeyMapper"
    private let secretBase32: String = "HULDBSUWJFXSFS5MDUSM6COSUBUGKM5N"

    public private(set) var isUnlocked: Bool = false
    private var failedAttempts: Int = 0
    private var lockoutUntil: TimeInterval = 0

    public var rawSecret: String {
        return secretBase32
    }

    public var formattedSecret: String {
        let chars = Array(secretBase32)
        var groups: [String] = []
        var idx = 0
        while idx < chars.count {
            let end = min(idx + 4, chars.count)
            groups.append(String(chars[idx..<end]))
            idx = end
        }
        return groups.joined(separator: " ")
    }

    public var otpauthURLString: String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/:?&="))
        let encIssuer = issuerName.addingPercentEncoding(withAllowedCharacters: allowed) ?? "Dota2M4KeyMapper"
        let encAcct = accountEmail.addingPercentEncoding(withAllowedCharacters: allowed) ?? accountEmail
        return "otpauth://totp/\(encIssuer):\(encAcct)?secret=\(secretBase32)&issuer=\(encIssuer)&algorithm=SHA1&digits=6&period=30"
    }

    public func generateQRCodeImage(pixelSize: CGFloat = 360) -> UIImage? {
        guard let data = otpauthURLString.data(using: .utf8),
              let qrFilter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        qrFilter.setValue(data, forKey: "inputMessage")
        qrFilter.setValue("M", forKey: "inputCorrectionLevel")
        guard var output = qrFilter.outputImage else { return nil }

        // Force pure black-on-white contrast so QR is razor sharp on every iOS device & display mode
        if let colorFilter = CIFilter(name: "CIFalseColor") {
            colorFilter.setValue(output, forKey: "inputImage")
            colorFilter.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor0")
            colorFilter.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor1")
            if let colored = colorFilter.outputImage {
                output = colored
            }
        }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let baseCG = context.createCGImage(output, from: output.extent) else { return nil }
        let targetSide = max(160, pixelSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide), format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: targetSide, height: targetSide))
            ctx.cgContext.interpolationQuality = .none
            ctx.cgContext.draw(baseCG, in: CGRect(x: 0, y: 0, width: targetSide, height: targetSide))
        }
    }

    private init() {
        if !isRequired || secretBase32.isEmpty {
            isUnlocked = true
        } else {
            isUnlocked = loadUnlockFlag()
        }
    }

    private func secretFingerprint() -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        let data = Data(secretBase32.utf8)
        data.withUnsafeBytes { buf in
            _ = CC_SHA256(buf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func storageKey() -> String {
        // v2 key ensures fresh in-game QR scan + 2FA activation appears on updated dylib installs
        return "Dota2M4_TOTP_Unlocked_v2_\(secretFingerprint())"
    }

    public func resetUnlock() {
        let key = storageKey()
        UserDefaults.standard.removeObject(forKey: key)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.dota2m4.totp.unlock",
            kSecAttrAccount as String: key
        ]
        SecItemDelete(baseQuery as CFDictionary)
        failedAttempts = 0
        lockoutUntil = 0
        if isRequired && !secretBase32.isEmpty {
            isUnlocked = false
        }
    }

    private func loadUnlockFlag() -> Bool {
        let key = storageKey()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.dota2m4.totp.unlock",
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           String(data: data, encoding: .utf8) == "verified" {
            return true
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func persistUnlockFlag() {
        let key = storageKey()
        UserDefaults.standard.set(true, forKey: key)
        if let valData = "verified".data(using: .utf8) {
            let baseQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.dota2m4.totp.unlock",
                kSecAttrAccount as String: key
            ]
            SecItemDelete(baseQuery as CFDictionary)
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = valData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            _ = SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func decodeBase32(_ input: String) -> [UInt8] {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var lookup: [Character: UInt8] = [:]
        for (i, ch) in alphabet.enumerated() { lookup[ch] = UInt8(i) }

        var bits = 0
        var value = 0
        var bytes: [UInt8] = []
        for ch in input.uppercased() {
            guard let idx = lookup[ch] else { continue }
            value = (value << 5) | Int(idx)
            bits += 5
            if bits >= 8 {
                bytes.append(UInt8((value >> (bits - 8)) & 0xFF))
                bits -= 8
            }
        }
        return bytes
    }

    private static func computeTOTP(secretBytes: [UInt8], counter: UInt64) -> String {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        var bigEndianCounter = counter.bigEndian
        withUnsafeBytes(of: &bigEndianCounter) { counterBuf in
            secretBytes.withUnsafeBytes { keyBuf in
                CCHmac(
                    CCHmacAlgorithm(kCCHmacAlgSHA1),
                    keyBuf.baseAddress,
                    secretBytes.count,
                    counterBuf.baseAddress,
                    counterBuf.count,
                    &mac
                )
            }
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let truncated: UInt32 =
            (UInt32(mac[offset] & 0x7F) << 24) |
            (UInt32(mac[offset + 1]) << 16) |
            (UInt32(mac[offset + 2]) << 8) |
            UInt32(mac[offset + 3])
        return String(format: "%06u", truncated % 1_000_000)
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    public func verifyAndUnlock(_ rawCode: String) -> (ok: Bool, message: String) {
        if isUnlocked { return (true, "ปลดล็อกแล้ว") }

        let now = Date().timeIntervalSince1970
        if now < lockoutUntil {
            let remain = Int(ceil(lockoutUntil - now))
            return (false, "กรอกผิดหลายครั้ง กรุณารอ \(remain) วินาที")
        }

        let cleaned = rawCode.filter { $0.isNumber }
        guard cleaned.count == 6 else {
            return (false, "กรุณากรอกรหัส 6 หลักให้ครบ")
        }

        let keyBytes = TOTPAuthManager.decodeBase32(secretBase32)
        guard !keyBytes.isEmpty else {
            return (false, "ไม่พบคีย์ Secret ในแพ็กเกจ")
        }

        let currentStep = UInt64(floor(now / 30.0))
        var matched = false
        for delta in [-1, 0, 1] {
            let stepInt = Int64(currentStep) + Int64(delta)
            if stepInt < 0 { continue }
            let expected = TOTPAuthManager.computeTOTP(secretBytes: keyBytes, counter: UInt64(stepInt))
            if TOTPAuthManager.constantTimeEqual(cleaned, expected) {
                matched = true
            }
        }

        if matched {
            failedAttempts = 0
            isUnlocked = true
            persistUnlockFlag()
            return (true, "ยืนยันสำเร็จ! ปลดล็อกใช้งานถาวรแล้ว")
        } else {
            failedAttempts += 1
            if failedAttempts >= 5 {
                lockoutUntil = now + 30.0
                failedAttempts = 0
                return (false, "รหัสผิด 5 ครั้ง ล็อกชั่วคราว 30 วินาที")
            }
            return (false, "รหัส 6 หลักไม่ถูกต้อง (ลองใหม่จาก Google Authenticator)")
        }
    }
}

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
    var currentRadiusPt: CGFloat = 28
    weak var dotView: UIView?
    weak var keyLabel: UILabel?
    weak var tagLabel: UILabel?

    init(bindingId: String, radiusPt: CGFloat, frame: CGRect) {
        self.bindingId = bindingId
        self.currentRadiusPt = radiusPt
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) {
        self.bindingId = ""
        super.init(coder: coder)
    }

    func applyDiameter(_ diameter: CGFloat, uiScale: CGFloat) {
        let c = center
        bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        center = c
        layer.cornerRadius = diameter * 0.5
        dotView?.frame = CGRect(x: diameter * 0.5 - 2.5, y: diameter * 0.5 - 2.5, width: 5, height: 5)
        keyLabel?.frame = CGRect(x: 2, y: max(2, diameter * 0.5 - 15), width: diameter - 4, height: 13)
        keyLabel?.font = UIFont.monospacedSystemFont(ofSize: max(8.5, 10.5 * uiScale), weight: .bold)
        tagLabel?.frame = CGRect(x: 2, y: min(diameter - 12, diameter * 0.5 + 3), width: diameter - 4, height: 10)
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

// Intercepts stray physical Right-Clicks (preventing raw iPadOS taps/pings while GCMouse walks)
// AND intercepts battlefield clicks while Minimap Pan finger #1 is held or within its 160ms cancel cooldown.
// Completely transparent (point(inside:) == false) for all normal Left-Clicks & finger touches!
private final class MinimapClickGuardView: UIView {
    var isGameplayActiveProvider: (() -> Bool)?
    var isMinimapActiveProvider: (() -> Bool)?
    var swallowAllUntilProvider: (() -> CFTimeInterval)?
    var minimapFrameProvider: (() -> CGRect)?
    var onBattlefieldClick: ((CGPoint, Bool) -> Void)?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard isGameplayActiveProvider?() ?? false else { return false }

        var isSecondary = false
        if #available(iOS 13.4, *) {
            if let mask = event?.buttonMask, mask.contains(.secondary) {
                isSecondary = true
            }
        }
        // Always swallow raw iPadOS secondary (Right-Click) touches on the game canvas so ONLY GCMouse handles 1-click walk!
        if isSecondary {
            return true
        }

        let minimapHeld = isMinimapActiveProvider?() ?? false
        let inCooldown = CACurrentMediaTime() < (swallowAllUntilProvider?() ?? 0)
        guard minimapHeld || inCooldown else { return false }

        if let mapFrame = minimapFrameProvider?(), mapFrame.contains(point) {
            return false
        }
        return super.point(inside: point, with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        let pt = t.location(in: self)
        var isSecondary = false
        if #available(iOS 13.4, *) {
            if let mask = event?.buttonMask, mask.contains(.secondary) {
                isSecondary = true
            }
        }
        onBattlefieldClick?(pt, isSecondary)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

/// Universal Screen & Safe-Area Auto-Scaler for all iPhones & iPads (iOS 15.0+)
/// Reference calibration: iPad Air 11" (M4) landscape 1180x820 pt.
/// Uses MOBA HUD corner/edge anchoring (Left HUD -> safeLeft, Right HUD -> safeRight, Center HUD -> safeMidX)
/// scaled uniformly by min(safeH/820, safeW/1180) so buttons stay pixel-accurate on iPad Air 11" M4
/// AND automatically adapt to every iPhone (Notch / Dynamic Island), iPad mini, iPad Pro 13", Split View & Stage Manager.
public struct AdaptiveScreenMetrics {
    public static let refWidth: CGFloat = 1180.0
    public static let refHeight: CGFloat = 820.0

    public let bounds: CGSize
    public let safeInsets: UIEdgeInsets
    public let safeRect: CGRect
    public let scale: CGFloat
    public let uiScale: CGFloat

    public var layoutSignature: String {
        return "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))_\(Int(safeInsets.top.rounded()))_\(Int(safeInsets.left.rounded()))_\(Int(safeInsets.bottom.rounded()))_\(Int(safeInsets.right.rounded()))"
    }

    public static func current(for window: UIWindow?, useReferenceSpace: Bool = false) -> AdaptiveScreenMetrics {
        if useReferenceSpace {
            let sz = CGSize(width: refWidth, height: refHeight)
            return AdaptiveScreenMetrics(
                bounds: sz,
                safeInsets: .zero,
                safeRect: CGRect(origin: .zero, size: sz),
                scale: 1.0,
                uiScale: 1.0
            )
        }
        let rawBounds = window?.bounds.size ?? CGSize(width: refWidth, height: refHeight)
        let w = rawBounds.width >= 100 ? rawBounds.width : refWidth
        let h = rawBounds.height >= 100 ? rawBounds.height : refHeight
        let bounds = CGSize(width: w, height: h)
        let insets = window?.safeAreaInsets ?? .zero

        let sx = min(max(0, insets.left), w * 0.20)
        let sr = min(max(0, insets.right), w * 0.20)
        let st = min(max(0, insets.top), h * 0.16)
        let sb = min(max(0, insets.bottom), h * 0.16)
        let safeW = max(120, w - sx - sr)
        let safeH = max(120, h - st - sb)
        let safeRect = CGRect(x: sx, y: st, width: safeW, height: safeH)

        let rawScale = min(safeH / refHeight, safeW / refWidth)
        let scale = min(max(rawScale, 0.35), 1.65)
        let uiScale = min(max(rawScale, 0.44), 1.45)

        return AdaptiveScreenMetrics(
            bounds: bounds,
            safeInsets: UIEdgeInsets(top: st, left: sx, bottom: sb, right: sr),
            safeRect: safeRect,
            scale: scale,
            uiScale: uiScale
        )
    }

    public func project(refPct: CGPoint) -> CGPoint {
        let y = safeRect.minY + refPct.y * safeRect.height
        let x: CGFloat
        if refPct.x <= 0.32 {
            x = safeRect.minX + (refPct.x * AdaptiveScreenMetrics.refWidth) * scale
        } else if refPct.x >= 0.68 {
            x = safeRect.maxX - ((1.0 - refPct.x) * AdaptiveScreenMetrics.refWidth) * scale
        } else {
            x = safeRect.midX + ((refPct.x - 0.5) * AdaptiveScreenMetrics.refWidth) * scale
        }
        return CGPoint(
            x: min(max(4, x), bounds.width - 4),
            y: min(max(4, y), bounds.height - 4)
        )
    }

    public func resolve(xPct: CGFloat, yPct: CGFloat, isDeviceCalibrated: Bool) -> CGPoint {
        if isDeviceCalibrated {
            return CGPoint(
                x: min(max(4, bounds.width * xPct), bounds.width - 4),
                y: min(max(4, bounds.height * yPct), bounds.height - 4)
            )
        }
        return project(refPct: CGPoint(x: xPct, y: yPct))
    }

    public func projectLeftRect(refRect: CGRect) -> CGRect {
        let x = safeRect.minX + (refRect.minX * AdaptiveScreenMetrics.refWidth) * scale
        let y = safeRect.minY + refRect.minY * safeRect.height
        let w = max(28, (refRect.width * AdaptiveScreenMetrics.refWidth) * scale)
        let h = max(28, refRect.height * safeRect.height)
        let clampedX = min(max(2, x), max(2, bounds.width - w - 2))
        let clampedY = min(max(2, y), max(2, bounds.height - h - 2))
        return CGRect(x: clampedX, y: clampedY, width: min(w, bounds.width - 4), height: min(h, bounds.height - 4))
    }

    public func scaledDistance(_ refPt: CGFloat, min minVal: CGFloat, max maxVal: CGFloat) -> CGFloat {
        return min(max(minVal, refPt * uiScale), maxVal)
    }
}

@objc public final class EdgePanController: NSObject, UIGestureRecognizerDelegate {
    public static let overlayTag: Int = 994200

    private static let panModeKey = "Dota2M4_CameraPanMode_v1"
    private static let panSpeedKey = "Dota2M4_PanSpeed_v1"
    private static let edgeZoneKey = "Dota2M4_EdgeZone_v1"
    private static let walkSpeedKey = "Dota2M4_WalkSpeed_v1"
    private static let minimapRectKey = "Dota2M4_MinimapRect_v3"
    private static let cancelZoneKey = "Dota2M4_CancelZone_v1"

    private let defaultEdgeZonePt: CGFloat = 34
    private let defaultPanSpeed: CGFloat = 2.60
    private let defaultWalkSpeedPtPerSec: CGFloat = 260.0

    @objc public var edgeZonePt: CGFloat = 34
    @objc public var panSpeed: CGFloat = 2.60
    @objc public var walkSpeedPtPerSec: CGFloat = 260.0

    private let curveMode: String = "smooth"
    private let smoothingFactor: CGFloat = 0.82

    // Strictly right-half anchor so Right-Drag mode NEVER touches left-side movement joystick
    private let safeAnchorXPct: CGFloat = 0.7200
    private let safeAnchorYPct: CGFloat = 0.3600
    private let maxDragRadiusPt: CGFloat = 110
    private let defaultJoyXPct: CGFloat = 0.1300
    private let defaultJoyYPct: CGFloat = 0.8320
    private let joystickRadiusPt: CGFloat = 76

    // Tight safe inner Top-Left Minimap rect (strictly away from [↗] expand icon AND bottom (!) Ping/Chat/More bar!)
    private let defaultMinimapRectPct = CGRect(x: 0.044, y: 0.048, width: 0.104, height: 0.146)
    private var minimapRectPct = CGRect(x: 0.044, y: 0.048, width: 0.104, height: 0.146)
    private var hasCustomMinimapRect = false
    private var minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)
    private var isMinimapFingerHeld = false
    private var lastMinimapCancelTime: CFTimeInterval = 0
    private var swallowClicksUntil: CFTimeInterval = 0
    private var minimapBreakoutToken: Int = 0
    private var minimapClickGuardView: MinimapClickGuardView?

    // Red "Cancel Skill (X)" drag target for cancelling PC Aim-Cast without wasting cooldown
    private let defaultCancelZonePct = CGPoint(x: 0.910, y: 0.310)
    public private(set) var cancelZonePct = CGPoint(x: 0.910, y: 0.310)
    private var hasCustomCancelZone = false

    public private(set) var currentVirtualCursor = CGPoint(x: 590, y: 410)
    private var activeScreenBounds = CGSize(width: 1180, height: 820)
    private var lastLayoutSignature: String = ""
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
    private var isJoystickFingerActive = false
    private var isAutoWalking = false
    private var autoWalkEndTime: CFTimeInterval = 0
    private var autoWalkAngle: CGFloat = 0
    private var rightClickDownTime: CFTimeInterval = 0
    private var walkSessionToken: Int = 0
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
    private var walkSpeedValueLabel: UILabel?
    private var walkSpeedSlider: UISlider?

    // Google Authenticator 2FA In-Game QR Scan + Unlock Modal
    private var authModalView: UIView?
    private var authDigitLabels: [UILabel] = []
    private var authStatusLabel: UILabel?
    private var authCodeBuffer: String = ""
    private var authShowQRStep: Bool = true
    private var userDismissedAuthModal: Bool = false
    private var lastOverlayZCheckTime: CFTimeInterval = 0

    private var editOverlayView: UIView?
    private var keyModalView: UIView?
    private var modalCaptureBtn: UIButton?
    private var modalModeButtons: [BindingTriggerMode: UIButton] = [:]
    private var modalRangeLabel: UILabel?
    private var modalRangeSlider: UISlider?
    private var modalRadiusLabel: UILabel?
    private var modalRadiusSlider: UISlider?
    private var modalEditingId: String? = nil
    private var modalSelectedHid: Int = 8 // Default 'E'
    private var modalSelectedKeyName: String = "E"
    private var modalSelectedMode: BindingTriggerMode = .aimcast
    private var modalSelectedRange: CGFloat = 105
    private var modalSelectedRadius: CGFloat = 28
    private var pinchStartRadiusPt: CGFloat = 28
    private var pinchStartMinimapSize: CGSize = .zero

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
        return TOTPAuthManager.shared.isUnlocked && isEnabled && !isEditMode
    }

    public var cameraPanMode: CameraPanMode {
        return CameraPanMode(rawValue: cameraPanModeRaw) ?? .minimap
    }

    public var onMouseAuxButton: ((Int, Bool) -> Void)?
    public var onPanDirectionChanged: ((String) -> Void)?
    public var joystickCenterPctProvider: (() -> CGPoint)?
    public var joystickScreenPointProvider: (() -> CGPoint)?
    public var bindingsProvider: (() -> [KeyBinding])?
    public var onBindingMoved: ((String, CGFloat, CGFloat) -> Void)?
    public var onBindingRadiusChanged: ((String, CGFloat) -> Void)?
    public var onAddBinding: ((Int, String, BindingTriggerMode, CGFloat, CGFloat) -> Void)?
    public var onUpdateBindingMeta: ((String, Int, String, BindingTriggerMode, CGFloat, CGFloat) -> Void)?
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
        let savedWalk = UserDefaults.standard.double(forKey: EdgePanController.walkSpeedKey)
        if savedWalk >= 140 && savedWalk <= 480 {
            walkSpeedPtPerSec = CGFloat(savedWalk)
        } else {
            walkSpeedPtPerSec = defaultWalkSpeedPtPerSec
        }
        loadSavedZones()
    }

    public func currentScreenMetrics() -> AdaptiveScreenMetrics {
        let win = attachedWindow ?? EdgePanController.findGameWindow()
        return AdaptiveScreenMetrics.current(for: win, useReferenceSpace: useFullScreenOutputCoords)
    }

    public func currentCancelScreenPoint() -> CGPoint {
        let metrics = currentScreenMetrics()
        return metrics.resolve(xPct: cancelZonePct.x, yPct: cancelZonePct.y, isDeviceCalibrated: hasCustomCancelZone)
    }

    private func loadSavedZones() {
        if let arr = UserDefaults.standard.array(forKey: EdgePanController.minimapRectKey) as? [Double], arr.count == 4 {
            minimapRectPct = CGRect(x: arr[0], y: arr[1], width: arr[2], height: arr[3])
            hasCustomMinimapRect = true
        } else {
            minimapRectPct = defaultMinimapRectPct
            hasCustomMinimapRect = false
        }
        minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)

        if let cArr = UserDefaults.standard.array(forKey: EdgePanController.cancelZoneKey) as? [Double], cArr.count == 2 {
            cancelZonePct = CGPoint(x: cArr[0], y: cArr[1])
            hasCustomCancelZone = true
        } else {
            cancelZonePct = defaultCancelZonePct
            hasCustomCancelZone = false
        }
    }

    private func saveZones() {
        if hasCustomMinimapRect {
            UserDefaults.standard.set(
                [Double(minimapRectPct.origin.x), Double(minimapRectPct.origin.y), Double(minimapRectPct.width), Double(minimapRectPct.height)],
                forKey: EdgePanController.minimapRectKey
            )
        }
        if hasCustomCancelZone {
            UserDefaults.standard.set(
                [Double(cancelZonePct.x), Double(cancelZonePct.y)],
                forKey: EdgePanController.cancelZoneKey
            )
        }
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowMetricsChanged),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
        if let mouse = GCMouse.current {
            bindMouse(mouse)
        }
        setupDisplayLoop()
        attachHoverToGameWindow(retriesLeft: 16)
    }

    @objc private func handleWindowMetricsChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            self?.relayoutOverlaysForCurrentWindow()
        }
    }

    private func relayoutOverlaysForCurrentWindow() {
        guard let window = EdgePanController.findGameWindow() else { return }
        if attachedWindow !== window {
            attachedWindow = window
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
            hover.delegate = self
            window.addGestureRecognizer(hover)
        }
        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        activeScreenBounds = metrics.bounds
        lastLayoutSignature = metrics.layoutSignature
        currentVirtualCursor = CGPoint(
            x: min(max(0, currentVirtualCursor.x), metrics.bounds.width),
            y: min(max(0, currentVirtualCursor.y), metrics.bounds.height)
        )
        if showFloatingToggle {
            let shouldShowAuth = (authModalView != nil) || !userDismissedAuthModal
            let wasSpeedOpen = (speedPanelView != nil)
            installFloatingToolbar(in: window, autoShowAuthModal: shouldShowAuth)
            if wasSpeedOpen && TOTPAuthManager.shared.isUnlocked {
                speedPanelView?.removeFromSuperview()
                speedPanelView = nil
                toggleSpeedPanel()
            }
            if isEditMode {
                rebuildEditOverlay()
            }
            if let guardView = minimapClickGuardView {
                guardView.frame = window.bounds
            } else {
                ensureMinimapClickGuard()
            }
            if let capture = aimCaptureView {
                capture.frame = window.bounds
            }
            if let wrap = aimBannerWrap {
                let bw = min(548, max(220, metrics.safeRect.width - 16))
                let topY = max(36, metrics.safeRect.minY + 32)
                wrap.frame = CGRect(x: metrics.safeRect.minX + (metrics.safeRect.width - bw) * 0.5, y: topY, width: bw, height: 28)
            }
        }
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
            let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
            self.activeScreenBounds = metrics.bounds
            self.lastLayoutSignature = metrics.layoutSignature
            self.currentVirtualCursor = CGPoint(x: metrics.bounds.width * 0.5, y: metrics.bounds.height * 0.5)

            let hover = UIHoverGestureRecognizer(target: self, action: #selector(self.handleHover(_:)))
            hover.delegate = self
            window.addGestureRecognizer(hover)

            if self.showFloatingToggle {
                self.installFloatingToolbar(in: window, autoShowAuthModal: true)
            }
            self.ensureMinimapClickGuard()
        }
    }

    // MARK: - Compact In-Game Top Bar & One-Time Google Authenticator 2FA Gate (Responsive iPhone + iPad)
    private func installFloatingToolbar(in window: UIWindow, autoShowAuthModal: Bool = true) {
        toolbarContainer?.removeFromSuperview()
        toolbarContainer = nil

        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        let topY = max(6, metrics.safeInsets.top + 2)

        if !TOTPAuthManager.shared.isUnlocked {
            let lockW = min(142, max(116, metrics.safeRect.width - 16))
            let lockH: CGFloat = 26
            let container = UIView(frame: CGRect(x: metrics.safeRect.minX + (metrics.safeRect.width - lockW) * 0.5, y: topY, width: lockW, height: lockH))
            container.tag = EdgePanController.overlayTag
            container.backgroundColor = UIColor(red: 0.08, green: 0.06, blue: 0.04, alpha: 0.92)
            container.layer.cornerRadius = 7
            container.layer.borderWidth = 1
            container.layer.borderColor = UIColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 0.85).cgColor
            container.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

            let lockBtn = makeBarButton(
                frame: CGRect(x: 3, y: 2, width: lockW - 6, height: 22),
                title: "🔒 ยืนยัน 2FA",
                bg: UIColor(red: 0.82, green: 0.48, blue: 0.06, alpha: 0.95)
            )
            lockBtn.addTarget(self, action: #selector(openAuthModalFromToolbar), for: .touchUpInside)
            container.addSubview(lockBtn)
            window.addSubview(container)
            self.toolbarContainer = container
            if autoShowAuthModal {
                showAuthLockModal(in: window)
            }
            return
        }

        let barW = min(310, max(246, metrics.safeRect.width - 12))
        let barH: CGFloat = 26
        let container = UIView(frame: CGRect(x: metrics.safeRect.minX + (metrics.safeRect.width - barW) * 0.5, y: topY, width: barW, height: barH))
        container.tag = EdgePanController.overlayTag
        container.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.86)
        container.layer.cornerRadius = 7
        container.layer.borderWidth = 1
        container.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        container.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

        let gap: CGFloat = 3
        let innerW = barW - 6 - gap * 4
        let w0 = floor(innerW * 0.19)
        let w1 = floor(innerW * 0.20)
        let w2 = floor(innerW * 0.20)
        let w3 = floor(innerW * 0.20)
        let w4 = max(44, innerW - (w0 + w1 + w2 + w3))
        var curX: CGFloat = 3

        let onBtn = makeBarButton(
            frame: CGRect(x: curX, y: 2, width: w0, height: 22),
            title: isEnabled ? "M4 ON" : "M4 OFF",
            bg: isEnabled ? UIColor(red: 0.85, green: 0.27, blue: 0.21, alpha: 0.92) : UIColor(white: 0.22, alpha: 0.82)
        )
        onBtn.addTarget(self, action: #selector(toggleEnabled), for: .touchUpInside)
        curX += w0 + gap

        let modeTitle = cameraPanMode == .minimap ? "MAP" : "R-DRAG"
        let modeBg = cameraPanMode == .minimap
            ? UIColor(red: 0.14, green: 0.45, blue: 0.82, alpha: 0.92)
            : UIColor(red: 0.46, green: 0.28, blue: 0.78, alpha: 0.92)
        let mBtn = makeBarButton(frame: CGRect(x: curX, y: 2, width: w1, height: 22), title: modeTitle, bg: modeBg)
        mBtn.addTarget(self, action: #selector(toggleCameraMode), for: .touchUpInside)
        curX += w1 + gap

        let spdTitle = String(format: "%.1fx", Double(panSpeed))
        let sBtn = makeBarButton(frame: CGRect(x: curX, y: 2, width: w2, height: 22), title: spdTitle, bg: UIColor(red: 0.08, green: 0.52, blue: 0.58, alpha: 0.92))
        sBtn.addTarget(self, action: #selector(toggleSpeedPanel), for: .touchUpInside)
        curX += w2 + gap

        let eBtn = makeBarButton(
            frame: CGRect(x: curX, y: 2, width: w3, height: 22),
            title: isEditMode ? "SAVE" : "EDIT",
            bg: isEditMode ? UIColor(red: 0.13, green: 0.65, blue: 0.32, alpha: 0.96) : UIColor(red: 0.82, green: 0.55, blue: 0.10, alpha: 0.92)
        )
        eBtn.addTarget(self, action: #selector(toggleEditMode), for: .touchUpInside)
        curX += w3 + gap

        let aBtn = makeBarButton(
            frame: CGRect(x: curX, y: 2, width: w4, height: 22),
            title: isEditMode ? "+ ADD" : "F1",
            bg: isEditMode ? UIColor(red: 0.10, green: 0.58, blue: 0.36, alpha: 0.96) : UIColor(white: 0.22, alpha: 0.92)
        )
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

    @objc private func openAuthModalFromToolbar() {
        userDismissedAuthModal = false
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }
        showAuthLockModal(in: window)
    }

    @objc private func switchAuthToQRTab() {
        authShowQRStep = true
        if let win = attachedWindow ?? EdgePanController.findGameWindow() {
            showAuthLockModal(in: win, preserveCode: true)
        }
    }

    @objc private func switchAuthToCodeTab() {
        authShowQRStep = false
        if let win = attachedWindow ?? EdgePanController.findGameWindow() {
            showAuthLockModal(in: win, preserveCode: true)
        }
    }

    @objc private func copyAuthSecretTapped() {
        UIPasteboard.general.string = TOTPAuthManager.shared.rawSecret
        authStatusLabel?.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
        authStatusLabel?.text = "คัดลอกคีย์แล้ว! นำไปวางใน Google Authenticator ได้เลย"
    }

    @objc private func openGoogleAuthAppTapped() {
        guard let url = URL(string: TOTPAuthManager.shared.otpauthURLString) else { return }
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            DispatchQueue.main.async {
                if success {
                    self?.authStatusLabel?.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
                    self?.authStatusLabel?.text = "เปิด Google Authenticator แล้ว กลับมากรอกรหัส 6 หลักได้เลย"
                } else {
                    UIPasteboard.general.string = TOTPAuthManager.shared.rawSecret
                    self?.authStatusLabel?.textColor = UIColor(red: 0.98, green: 0.78, blue: 0.28, alpha: 1.0)
                    self?.authStatusLabel?.text = "ใช้มือถืออีกเครื่องสแกน QR หรือคัดลอกคีย์ให้แล้ว"
                }
            }
        }
    }

    private func makeQRContainerView(frame: CGRect) -> UIView {
        let box = UIView(frame: frame)
        box.backgroundColor = .white
        box.layer.cornerRadius = 10
        box.layer.masksToBounds = true
        let pad = max(6, floor(min(frame.width, frame.height) * 0.06))
        let imgView = UIImageView(frame: CGRect(x: pad, y: pad, width: frame.width - pad * 2, height: frame.height - pad * 2))
        imgView.contentMode = .scaleAspectFit
        imgView.layer.magnificationFilter = .nearest
        imgView.image = TOTPAuthManager.shared.generateQRCodeImage(pixelSize: 360)
        box.addSubview(imgView)
        return box
    }

    private func showAuthLockModal(in window: UIWindow, preserveCode: Bool = false) {
        authModalView?.removeFromSuperview()
        authDigitLabels = []
        if !preserveCode {
            authCodeBuffer = ""
        }

        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        let safe = metrics.safeRect
        let backdrop = UIView(frame: window.bounds)
        backdrop.tag = EdgePanController.overlayTag
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "ล้าง", "0", "⌫"]
        let canShowSideBySide = (safe.width >= 580 && safe.height >= 360)

        if canShowSideBySide {
            // iPad / Wide Screen: Live Scannable QR Code on LEFT + 6-Digit OTP Keypad on RIGHT simultaneously!
            let cardW = min(628, max(560, safe.width - 24))
            let cardH = min(392, max(348, safe.height - 20))
            let card = UIView(frame: CGRect(
                x: safe.minX + (safe.width - cardW) * 0.5,
                y: safe.minY + (safe.height - cardH) * 0.5,
                width: cardW,
                height: cardH
            ))
            card.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 0.98)
            card.layer.cornerRadius = 14
            card.layer.borderWidth = 1.5
            card.layer.borderColor = UIColor(red: 0.16, green: 0.78, blue: 0.44, alpha: 0.75).cgColor

            let leftW: CGFloat = floor(cardW * 0.44)
            let rightX = leftW + 10
            let rightW = cardW - rightX - 14

            let divider = UIView(frame: CGRect(x: leftW + 4, y: 16, width: 1, height: cardH - 32))
            divider.backgroundColor = UIColor.white.withAlphaComponent(0.10)
            card.addSubview(divider)

            // LEFT COLUMN: In-Game Scannable QR Code + Open Google Auth + Copy Key
            let qrTitle = UILabel(frame: CGRect(x: 14, y: 14, width: leftW - 20, height: 20))
            qrTitle.text = "1. สแกน QR ใน Google Auth"
            qrTitle.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            qrTitle.textColor = .white
            qrTitle.textAlignment = .center
            qrTitle.adjustsFontSizeToFitWidth = true
            qrTitle.minimumScaleFactor = 0.75
            card.addSubview(qrTitle)

            let acct = UILabel(frame: CGRect(x: 14, y: 36, width: leftW - 20, height: 16))
            acct.text = TOTPAuthManager.shared.accountEmail
            acct.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
            acct.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
            acct.textAlignment = .center
            acct.adjustsFontSizeToFitWidth = true
            acct.minimumScaleFactor = 0.7
            card.addSubview(acct)

            let qrSize = min(176, min(leftW - 44, cardH - 178))
            let qrBox = makeQRContainerView(frame: CGRect(
                x: 14 + (leftW - 20 - qrSize) * 0.5,
                y: 58,
                width: qrSize,
                height: qrSize
            ))
            card.addSubview(qrBox)

            let keyLbl = UILabel(frame: CGRect(x: 14, y: 64 + qrSize, width: leftW - 20, height: 22))
            keyLbl.text = TOTPAuthManager.shared.formattedSecret
            keyLbl.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
            keyLbl.textColor = UIColor(white: 0.74, alpha: 1.0)
            keyLbl.textAlignment = .center
            keyLbl.adjustsFontSizeToFitWidth = true
            keyLbl.minimumScaleFactor = 0.55
            card.addSubview(keyLbl)

            let actionY = cardH - 78
            let halfBtnW = floor((leftW - 26) * 0.5)
            let openAppBtn = makeBarButton(
                frame: CGRect(x: 14, y: actionY, width: halfBtnW, height: 28),
                title: "เปิดแอป Auth",
                bg: UIColor(red: 0.14, green: 0.48, blue: 0.88, alpha: 0.96)
            )
            openAppBtn.addTarget(self, action: #selector(openGoogleAuthAppTapped), for: .touchUpInside)
            card.addSubview(openAppBtn)

            let copyBtn = makeBarButton(
                frame: CGRect(x: 20 + halfBtnW, y: actionY, width: halfBtnW, height: 28),
                title: "คัดลอกคีย์",
                bg: UIColor(white: 0.22, alpha: 0.95)
            )
            copyBtn.addTarget(self, action: #selector(copyAuthSecretTapped), for: .touchUpInside)
            card.addSubview(copyBtn)

            let hideBtn = makeBarButton(
                frame: CGRect(x: 14, y: cardH - 42, width: leftW - 20, height: 28),
                title: "ซ่อนไว้ก่อน",
                bg: UIColor(white: 0.18, alpha: 0.92)
            )
            hideBtn.addTarget(self, action: #selector(hideAuthModalTemporarily), for: .touchUpInside)
            card.addSubview(hideBtn)

            // RIGHT COLUMN: 6-Digit OTP Input + Tactile Keypad + Unlock Button
            let codeTitle = UILabel(frame: CGRect(x: rightX, y: 14, width: rightW, height: 20))
            codeTitle.text = "2. กรอกรหัส 6 หลักเพื่อปลดล็อกครั้งแรก"
            codeTitle.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            codeTitle.textColor = .white
            codeTitle.textAlignment = .center
            codeTitle.adjustsFontSizeToFitWidth = true
            codeTitle.minimumScaleFactor = 0.72
            card.addSubview(codeTitle)

            let sub = UILabel(frame: CGRect(x: rightX, y: 36, width: rightW, height: 16))
            sub.text = "กดตัวเลขบนจอหรือพิมพ์จากคีย์บอร์ดแล้วกด Enter ได้เลย"
            sub.font = UIFont.systemFont(ofSize: 10, weight: .medium)
            sub.textColor = UIColor(white: 0.74, alpha: 1.0)
            sub.textAlignment = .center
            sub.adjustsFontSizeToFitWidth = true
            sub.minimumScaleFactor = 0.7
            card.addSubview(sub)

            let gap: CGFloat = 7
            let boxW = min(44, floor((rightW - gap * 5) / 6.0))
            let totalBoxW = boxW * 6 + gap * 5
            let boxStartX = rightX + (rightW - totalBoxW) * 0.5
            for i in 0..<6 {
                let lbl = UILabel(frame: CGRect(x: boxStartX + CGFloat(i) * (boxW + gap), y: 60, width: boxW, height: 46))
                lbl.text = "•"
                lbl.font = UIFont.monospacedSystemFont(ofSize: 21, weight: .bold)
                lbl.textColor = UIColor(white: 0.45, alpha: 1.0)
                lbl.textAlignment = .center
                lbl.backgroundColor = UIColor(red: 0.12, green: 0.15, blue: 0.21, alpha: 1.0)
                lbl.layer.cornerRadius = 8
                lbl.layer.borderWidth = 1.5
                lbl.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                lbl.layer.masksToBounds = true
                card.addSubview(lbl)
                authDigitLabels.append(lbl)
            }

            let statusLbl = UILabel(frame: CGRect(x: rightX, y: 112, width: rightW, height: 24))
            statusLbl.text = ""
            statusLbl.numberOfLines = 2
            statusLbl.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            statusLbl.textColor = UIColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
            statusLbl.textAlignment = .center
            statusLbl.adjustsFontSizeToFitWidth = true
            statusLbl.minimumScaleFactor = 0.7
            card.addSubview(statusLbl)
            self.authStatusLabel = statusLbl

            let kgapX: CGFloat = 8
            let kgapY: CGFloat = 7
            let kw = floor((rightW - kgapX * 2) / 3.0)
            let kStartY: CGFloat = 142
            let availKeyH = max(120, cardH - kStartY - 52)
            let kh = min(40, floor((availKeyH - kgapY * 3) / 4.0))

            for (idx, titleText) in keys.enumerated() {
                let row = idx / 3
                let col = idx % 3
                let btn = UIButton(type: .system)
                btn.frame = CGRect(
                    x: rightX + CGFloat(col) * (kw + kgapX),
                    y: kStartY + CGFloat(row) * (kh + kgapY),
                    width: kw,
                    height: kh
                )
                btn.setTitle(titleText, for: .normal)
                btn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: titleText.count > 1 ? 13 : 17, weight: .bold)
                btn.setTitleColor(.white, for: .normal)
                btn.backgroundColor = (titleText == "ล้าง" || titleText == "⌫")
                    ? UIColor(white: 0.20, alpha: 0.95)
                    : UIColor(red: 0.14, green: 0.18, blue: 0.25, alpha: 0.98)
                btn.layer.cornerRadius = 8
                btn.layer.borderWidth = 1
                btn.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
                btn.tag = idx
                btn.addTarget(self, action: #selector(handleAuthKeypadTap(_:)), for: .touchUpInside)
                card.addSubview(btn)
            }

            let verifyBtn = makeBarButton(
                frame: CGRect(x: rightX, y: cardH - 42, width: rightW, height: 30),
                title: "ยืนยันเปิดใช้งาน",
                bg: UIColor(red: 0.13, green: 0.68, blue: 0.34, alpha: 0.98)
            )
            verifyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            verifyBtn.addTarget(self, action: #selector(submitAuthCode), for: .touchUpInside)
            card.addSubview(verifyBtn)

            backdrop.addSubview(card)
            window.addSubview(backdrop)
            self.authModalView = backdrop
            refreshAuthDigitDisplay()
            return
        }

        // Compact Screen (iPhone landscape/portrait or narrow Split View): Clean 2-Tab Switcher [1. สแกน QR] / [2. ใส่รหัส 6 หลัก]
        let isLandscapeCompact = (safe.height < 420 && safe.width >= 420)
        let cardW = isLandscapeCompact ? min(540, max(410, safe.width - 16)) : min(336, max(284, safe.width - 18))
        let cardH = isLandscapeCompact ? min(266, max(218, safe.height - 14)) : min(424, max(336, safe.height - 18))
        let card = UIView(frame: CGRect(
            x: safe.minX + (safe.width - cardW) * 0.5,
            y: safe.minY + (safe.height - cardH) * 0.5,
            width: cardW,
            height: cardH
        ))
        card.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 0.98)
        card.layer.cornerRadius = 14
        card.layer.borderWidth = 1.5
        card.layer.borderColor = UIColor(red: 0.16, green: 0.78, blue: 0.44, alpha: 0.75).cgColor

        // Top 2-Tab Bar
        let tabW = floor((cardW - 30) * 0.5)
        let qrTabBtn = makeBarButton(
            frame: CGRect(x: 12, y: 10, width: tabW, height: 26),
            title: "1. สแกน QR",
            bg: authShowQRStep ? UIColor(red: 0.13, green: 0.65, blue: 0.34, alpha: 0.98) : UIColor(white: 0.18, alpha: 0.92)
        )
        qrTabBtn.addTarget(self, action: #selector(switchAuthToQRTab), for: .touchUpInside)
        card.addSubview(qrTabBtn)

        let codeTabBtn = makeBarButton(
            frame: CGRect(x: 18 + tabW, y: 10, width: tabW, height: 26),
            title: "2. ใส่รหัส 6 หลัก",
            bg: !authShowQRStep ? UIColor(red: 0.13, green: 0.65, blue: 0.34, alpha: 0.98) : UIColor(white: 0.18, alpha: 0.92)
        )
        codeTabBtn.addTarget(self, action: #selector(switchAuthToCodeTab), for: .touchUpInside)
        card.addSubview(codeTabBtn)

        if authShowQRStep {
            if isLandscapeCompact {
                let qrSize = min(168, cardH - 54)
                let qrBox = makeQRContainerView(frame: CGRect(x: 14, y: 44, width: qrSize, height: qrSize))
                card.addSubview(qrBox)

                let infoX = 24 + qrSize
                let infoW = cardW - infoX - 12

                let acct = UILabel(frame: CGRect(x: infoX, y: 44, width: infoW, height: 18))
                acct.text = "บัญชี: \(TOTPAuthManager.shared.accountEmail)"
                acct.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
                acct.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
                acct.adjustsFontSizeToFitWidth = true
                acct.minimumScaleFactor = 0.68
                card.addSubview(acct)

                let sub = UILabel(frame: CGRect(x: infoX, y: 64, width: infoW, height: 32))
                sub.text = "สแกน QR ด้วย Google Authenticator หรือกดปุ่มเปิดแอปด้านล่างเพื่อผูกบัญชีทันที"
                sub.numberOfLines = 2
                sub.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
                sub.textColor = UIColor(white: 0.80, alpha: 1.0)
                card.addSubview(sub)

                let statusLbl = UILabel(frame: CGRect(x: infoX, y: 98, width: infoW, height: 24))
                statusLbl.text = TOTPAuthManager.shared.formattedSecret
                statusLbl.numberOfLines = 2
                statusLbl.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
                statusLbl.textColor = UIColor(white: 0.70, alpha: 1.0)
                statusLbl.adjustsFontSizeToFitWidth = true
                statusLbl.minimumScaleFactor = 0.6
                card.addSubview(statusLbl)
                self.authStatusLabel = statusLbl

                let bHalf = floor((infoW - 6) * 0.5)
                let openBtn = makeBarButton(frame: CGRect(x: infoX, y: cardH - 74, width: bHalf, height: 28), title: "เปิดแอป Auth", bg: UIColor(red: 0.14, green: 0.48, blue: 0.88, alpha: 0.96))
                openBtn.addTarget(self, action: #selector(openGoogleAuthAppTapped), for: .touchUpInside)
                card.addSubview(openBtn)

                let copyBtn = makeBarButton(frame: CGRect(x: infoX + bHalf + 6, y: cardH - 74, width: bHalf, height: 28), title: "คัดลอกคีย์", bg: UIColor(white: 0.22, alpha: 0.95))
                copyBtn.addTarget(self, action: #selector(copyAuthSecretTapped), for: .touchUpInside)
                card.addSubview(copyBtn)

                let hideW = floor(infoW * 0.36)
                let hideBtn = makeBarButton(frame: CGRect(x: infoX, y: cardH - 40, width: hideW, height: 28), title: "ซ่อนไว้", bg: UIColor(white: 0.20, alpha: 0.95))
                hideBtn.addTarget(self, action: #selector(hideAuthModalTemporarily), for: .touchUpInside)
                card.addSubview(hideBtn)

                let nextBtn = makeBarButton(frame: CGRect(x: infoX + hideW + 6, y: cardH - 40, width: infoW - hideW - 6, height: 28), title: "สแกนแล้ว → ใส่รหัส", bg: UIColor(red: 0.13, green: 0.68, blue: 0.34, alpha: 0.98))
                nextBtn.addTarget(self, action: #selector(switchAuthToCodeTab), for: .touchUpInside)
                card.addSubview(nextBtn)
            } else {
                let acct = UILabel(frame: CGRect(x: 14, y: 42, width: cardW - 28, height: 18))
                acct.text = "บัญชี: \(TOTPAuthManager.shared.accountEmail)"
                acct.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
                acct.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
                acct.textAlignment = .center
                acct.adjustsFontSizeToFitWidth = true
                acct.minimumScaleFactor = 0.68
                card.addSubview(acct)

                let qrSize = min(192, min(cardW - 64, cardH - 186))
                let qrBox = makeQRContainerView(frame: CGRect(x: (cardW - qrSize) * 0.5, y: 66, width: qrSize, height: qrSize))
                card.addSubview(qrBox)

                let statusLbl = UILabel(frame: CGRect(x: 14, y: 72 + qrSize, width: cardW - 28, height: 24))
                statusLbl.text = TOTPAuthManager.shared.formattedSecret
                statusLbl.numberOfLines = 2
                statusLbl.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
                statusLbl.textColor = UIColor(white: 0.74, alpha: 1.0)
                statusLbl.textAlignment = .center
                statusLbl.adjustsFontSizeToFitWidth = true
                statusLbl.minimumScaleFactor = 0.6
                card.addSubview(statusLbl)
                self.authStatusLabel = statusLbl

                let bHalf = floor((cardW - 34) * 0.5)
                let openBtn = makeBarButton(frame: CGRect(x: 14, y: cardH - 78, width: bHalf, height: 28), title: "เปิด Google Auth", bg: UIColor(red: 0.14, green: 0.48, blue: 0.88, alpha: 0.96))
                openBtn.addTarget(self, action: #selector(openGoogleAuthAppTapped), for: .touchUpInside)
                card.addSubview(openBtn)

                let copyBtn = makeBarButton(frame: CGRect(x: 20 + bHalf, y: cardH - 78, width: bHalf, height: 28), title: "คัดลอกคีย์", bg: UIColor(white: 0.22, alpha: 0.95))
                copyBtn.addTarget(self, action: #selector(copyAuthSecretTapped), for: .touchUpInside)
                card.addSubview(copyBtn)

                let hideBtn = makeBarButton(frame: CGRect(x: 14, y: cardH - 42, width: 88, height: 30), title: "ซ่อนไว้", bg: UIColor(white: 0.20, alpha: 0.95))
                hideBtn.addTarget(self, action: #selector(hideAuthModalTemporarily), for: .touchUpInside)
                card.addSubview(hideBtn)

                let nextBtn = makeBarButton(frame: CGRect(x: 108, y: cardH - 42, width: cardW - 122, height: 30), title: "สแกนแล้ว → ใส่รหัส 6 หลัก", bg: UIColor(red: 0.13, green: 0.68, blue: 0.34, alpha: 0.98))
                nextBtn.addTarget(self, action: #selector(switchAuthToCodeTab), for: .touchUpInside)
                card.addSubview(nextBtn)
            }
        } else if isLandscapeCompact {
            let leftW = floor(cardW * 0.52)
            let rightX = leftW + 8
            let rightW = cardW - rightX - 12

            let acct = UILabel(frame: CGRect(x: 12, y: 42, width: leftW - 18, height: 16))
            acct.text = "บัญชี: \(TOTPAuthManager.shared.accountEmail)"
            acct.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
            acct.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
            acct.adjustsFontSizeToFitWidth = true
            acct.minimumScaleFactor = 0.7
            card.addSubview(acct)

            let gap: CGFloat = 5
            let boxW = floor((leftW - 24 - gap * 5) / 6.0)
            for i in 0..<6 {
                let lbl = UILabel(frame: CGRect(x: 12 + CGFloat(i) * (boxW + gap), y: 66, width: boxW, height: 40))
                lbl.text = "•"
                lbl.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .bold)
                lbl.textColor = UIColor(white: 0.45, alpha: 1.0)
                lbl.textAlignment = .center
                lbl.backgroundColor = UIColor(red: 0.12, green: 0.15, blue: 0.21, alpha: 1.0)
                lbl.layer.cornerRadius = 7
                lbl.layer.borderWidth = 1.5
                lbl.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                lbl.layer.masksToBounds = true
                card.addSubview(lbl)
                authDigitLabels.append(lbl)
            }

            let statusLbl = UILabel(frame: CGRect(x: 12, y: 112, width: leftW - 18, height: 32))
            statusLbl.text = ""
            statusLbl.numberOfLines = 2
            statusLbl.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            statusLbl.textColor = UIColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
            statusLbl.adjustsFontSizeToFitWidth = true
            statusLbl.minimumScaleFactor = 0.7
            card.addSubview(statusLbl)
            self.authStatusLabel = statusLbl

            let hideW = floor((leftW - 24) * 0.38)
            let hideBtn = makeBarButton(frame: CGRect(x: 12, y: cardH - 40, width: hideW, height: 28), title: "ซ่อนไว้", bg: UIColor(white: 0.24, alpha: 0.95))
            hideBtn.addTarget(self, action: #selector(hideAuthModalTemporarily), for: .touchUpInside)
            card.addSubview(hideBtn)

            let verifyBtn = makeBarButton(frame: CGRect(x: 18 + hideW, y: cardH - 40, width: leftW - 24 - hideW - 6, height: 28), title: "ยืนยันเปิดใช้", bg: UIColor(red: 0.13, green: 0.68, blue: 0.34, alpha: 0.98))
            verifyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
            verifyBtn.addTarget(self, action: #selector(submitAuthCode), for: .touchUpInside)
            card.addSubview(verifyBtn)

            let kgapX: CGFloat = 6
            let kgapY: CGFloat = 5
            let kw = floor((rightW - kgapX * 2) / 3.0)
            let kh = floor((cardH - 52 - kgapY * 3) / 4.0)
            for (idx, titleText) in keys.enumerated() {
                let row = idx / 3
                let col = idx % 3
                let btn = UIButton(type: .system)
                btn.frame = CGRect(
                    x: rightX + CGFloat(col) * (kw + kgapX),
                    y: 42 + CGFloat(row) * (kh + kgapY),
                    width: kw,
                    height: kh
                )
                btn.setTitle(titleText, for: .normal)
                btn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: titleText.count > 1 ? 11.5 : 15.5, weight: .bold)
                btn.setTitleColor(.white, for: .normal)
                btn.backgroundColor = (titleText == "ล้าง" || titleText == "⌫")
                    ? UIColor(white: 0.20, alpha: 0.95)
                    : UIColor(red: 0.14, green: 0.18, blue: 0.25, alpha: 0.98)
                btn.layer.cornerRadius = 7
                btn.layer.borderWidth = 1
                btn.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
                btn.tag = idx
                btn.addTarget(self, action: #selector(handleAuthKeypadTap(_:)), for: .touchUpInside)
                card.addSubview(btn)
            }
        } else {
            let acct = UILabel(frame: CGRect(x: 16, y: 44, width: cardW - 32, height: 18))
            acct.text = "บัญชี: \(TOTPAuthManager.shared.accountEmail)"
            acct.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
            acct.textColor = UIColor(red: 0.30, green: 0.92, blue: 0.54, alpha: 1.0)
            acct.textAlignment = .center
            acct.adjustsFontSizeToFitWidth = true
            acct.minimumScaleFactor = 0.7
            card.addSubview(acct)

            let gap: CGFloat = 7
            let boxW = min(40, floor((cardW - 32 - gap * 5) / 6.0))
            let totalW = boxW * 6 + gap * 5
            let startX = (cardW - totalW) * 0.5
            for i in 0..<6 {
                let lbl = UILabel(frame: CGRect(x: startX + CGFloat(i) * (boxW + gap), y: 70, width: boxW, height: 44))
                lbl.text = "•"
                lbl.font = UIFont.monospacedSystemFont(ofSize: 21, weight: .bold)
                lbl.textColor = UIColor(white: 0.45, alpha: 1.0)
                lbl.textAlignment = .center
                lbl.backgroundColor = UIColor(red: 0.12, green: 0.15, blue: 0.21, alpha: 1.0)
                lbl.layer.cornerRadius = 8
                lbl.layer.borderWidth = 1.5
                lbl.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                lbl.layer.masksToBounds = true
                card.addSubview(lbl)
                authDigitLabels.append(lbl)
            }

            let statusLbl = UILabel(frame: CGRect(x: 16, y: 120, width: cardW - 32, height: 20))
            statusLbl.text = ""
            statusLbl.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            statusLbl.textColor = UIColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
            statusLbl.textAlignment = .center
            statusLbl.adjustsFontSizeToFitWidth = true
            statusLbl.minimumScaleFactor = 0.72
            card.addSubview(statusLbl)
            self.authStatusLabel = statusLbl

            let kgapX: CGFloat = 8
            let kgapY: CGFloat = 7
            let kw = floor((cardW - 36 - kgapX * 2) / 3.0)
            let kStartY: CGFloat = 148
            let availKeyH = max(116, cardH - kStartY - 50)
            let kh = min(40, floor((availKeyH - kgapY * 3) / 4.0))
            let kStartX = (cardW - (kw * 3 + kgapX * 2)) * 0.5

            for (idx, titleText) in keys.enumerated() {
                let row = idx / 3
                let col = idx % 3
                let btn = UIButton(type: .system)
                btn.frame = CGRect(
                    x: kStartX + CGFloat(col) * (kw + kgapX),
                    y: kStartY + CGFloat(row) * (kh + kgapY),
                    width: kw,
                    height: kh
                )
                btn.setTitle(titleText, for: .normal)
                btn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: titleText.count > 1 ? 13 : 17, weight: .bold)
                btn.setTitleColor(.white, for: .normal)
                btn.backgroundColor = (titleText == "ล้าง" || titleText == "⌫")
                    ? UIColor(white: 0.20, alpha: 0.95)
                    : UIColor(red: 0.14, green: 0.18, blue: 0.25, alpha: 0.98)
                btn.layer.cornerRadius = 8
                btn.layer.borderWidth = 1
                btn.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
                btn.tag = idx
                btn.addTarget(self, action: #selector(handleAuthKeypadTap(_:)), for: .touchUpInside)
                card.addSubview(btn)
            }

            let hideBtn = makeBarButton(frame: CGRect(x: 18, y: cardH - 42, width: 88, height: 30), title: "ซ่อนไว้ก่อน", bg: UIColor(white: 0.24, alpha: 0.95))
            hideBtn.addTarget(self, action: #selector(hideAuthModalTemporarily), for: .touchUpInside)
            card.addSubview(hideBtn)

            let verifyBtn = makeBarButton(frame: CGRect(x: 112, y: cardH - 42, width: cardW - 130, height: 30), title: "ยืนยันเปิดใช้งาน", bg: UIColor(red: 0.13, green: 0.68, blue: 0.34, alpha: 0.98))
            verifyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            verifyBtn.addTarget(self, action: #selector(submitAuthCode), for: .touchUpInside)
            card.addSubview(verifyBtn)
        }

        backdrop.addSubview(card)
        window.addSubview(backdrop)
        self.authModalView = backdrop
        refreshAuthDigitDisplay()
    }

    private func refreshAuthDigitDisplay() {
        let chars = Array(authCodeBuffer)
        for i in 0..<authDigitLabels.count {
            if i < chars.count {
                authDigitLabels[i].text = String(chars[i])
                authDigitLabels[i].textColor = .white
                authDigitLabels[i].layer.borderColor = UIColor(red: 0.22, green: 0.85, blue: 0.48, alpha: 0.95).cgColor
            } else {
                authDigitLabels[i].text = "•"
                authDigitLabels[i].textColor = UIColor(white: 0.45, alpha: 1.0)
                authDigitLabels[i].layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
            }
        }
    }

    @objc private func handleAuthKeypadTap(_ sender: UIButton) {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "ล้าง", "0", "⌫"]
        guard sender.tag >= 0 && sender.tag < keys.count else { return }
        let label = keys[sender.tag]
        if label == "ล้าง" {
            authCodeBuffer = ""
            authStatusLabel?.text = ""
        } else if label == "⌫" {
            if !authCodeBuffer.isEmpty { authCodeBuffer.removeLast() }
            authStatusLabel?.text = ""
        } else if authCodeBuffer.count < 6 {
            authCodeBuffer.append(label)
            authStatusLabel?.text = ""
        }
        refreshAuthDigitDisplay()
    }

    @objc private func hideAuthModalTemporarily() {
        userDismissedAuthModal = true
        authModalView?.removeFromSuperview()
        authModalView = nil
    }

    @objc private func submitAuthCode() {
        let result = TOTPAuthManager.shared.verifyAndUnlock(authCodeBuffer)
        if result.ok {
            authStatusLabel?.textColor = UIColor(red: 0.25, green: 0.95, blue: 0.52, alpha: 1.0)
            authStatusLabel?.text = result.message
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(380)) { [weak self] in
                guard let self = self else { return }
                self.authModalView?.removeFromSuperview()
                self.authModalView = nil
                if let win = self.attachedWindow ?? EdgePanController.findGameWindow() {
                    self.installFloatingToolbar(in: win)
                }
            }
        } else {
            authStatusLabel?.textColor = UIColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
            authStatusLabel?.text = result.message
            authCodeBuffer = ""
            refreshAuthDigitDisplay()
        }
    }

    public func handleAuthHardwareKey(hidUsage: Int) -> Bool {
        guard !TOTPAuthManager.shared.isUnlocked, authModalView != nil else { return false }
        var didTypeDigit = false
        switch hidUsage {
        case 30...38:
            if authCodeBuffer.count < 6 { authCodeBuffer.append("\(hidUsage - 29)") }
            didTypeDigit = true
        case 39, 98:
            if authCodeBuffer.count < 6 { authCodeBuffer.append("0") }
            didTypeDigit = true
        case 89...97:
            if authCodeBuffer.count < 6 { authCodeBuffer.append("\(hidUsage - 88)") }
            didTypeDigit = true
        case 42:
            if !authCodeBuffer.isEmpty { authCodeBuffer.removeLast() }
            didTypeDigit = true
        case 40, 88:
            submitAuthCode()
            return true
        default:
            return true
        }
        if didTypeDigit && authDigitLabels.isEmpty && authShowQRStep {
            authShowQRStep = false
            if let win = attachedWindow ?? EdgePanController.findGameWindow() {
                showAuthLockModal(in: win, preserveCode: true)
            }
            return true
        }
        refreshAuthDigitDisplay()
        return true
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
            stopAutoWalk()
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

    // MARK: - Live In-Game Camera Speed, Edge Zone & 1-Click Walk Speed Popover
    @objc private func toggleSpeedPanel() {
        if let existing = speedPanelView {
            existing.removeFromSuperview()
            speedPanelView = nil
            return
        }
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }

        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        let safe = metrics.safeRect
        let pw = min(296, max(240, safe.width - 16))
        let ph: CGFloat = TOTPAuthManager.shared.isRequired ? 214 : 178
        let topY = min(max(36, safe.minY + 32), max(36, safe.maxY - ph - 6))
        let panel = UIView(frame: CGRect(x: safe.minX + (safe.width - pw) * 0.5, y: topY, width: pw, height: ph))
        panel.tag = EdgePanController.overlayTag
        panel.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 0.94)
        panel.layer.cornerRadius = 10
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor(red: 0.20, green: 0.72, blue: 0.85, alpha: 0.55).cgColor
        panel.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]

        let spdLbl = UILabel(frame: CGRect(x: 12, y: 10, width: pw - 92, height: 18))
        spdLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        spdLbl.textColor = .white
        spdLbl.adjustsFontSizeToFitWidth = true
        spdLbl.minimumScaleFactor = 0.75
        spdLbl.text = String(format: "ความไวเลื่อนจอ: %.1fx", Double(panSpeed))
        panel.addSubview(spdLbl)
        self.speedValueLabel = spdLbl

        let minusBtn = makeBarButton(frame: CGRect(x: pw - 76, y: 8, width: 30, height: 22), title: "-", bg: UIColor(white: 0.24, alpha: 0.95))
        minusBtn.addTarget(self, action: #selector(decreaseSpeed), for: .touchUpInside)
        panel.addSubview(minusBtn)

        let plusBtn = makeBarButton(frame: CGRect(x: pw - 42, y: 8, width: 30, height: 22), title: "+", bg: UIColor(red: 0.08, green: 0.52, blue: 0.58, alpha: 0.95))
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

        let walkLbl = UILabel(frame: CGRect(x: 12, y: 120, width: pw - 24, height: 18))
        walkLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        walkLbl.textColor = UIColor(red: 0.35, green: 0.95, blue: 0.58, alpha: 1.0)
        walkLbl.text = "ระยะเดินคลิก 1 ครั้ง: \(Int(walkSpeedPtPerSec)) pt/s"
        panel.addSubview(walkLbl)
        self.walkSpeedValueLabel = walkLbl

        let wSlider = UISlider(frame: CGRect(x: 12, y: 142, width: pw - 24, height: 24))
        wSlider.minimumValue = 150
        wSlider.maximumValue = 450
        wSlider.value = Float(walkSpeedPtPerSec)
        wSlider.minimumTrackTintColor = UIColor(red: 0.16, green: 0.78, blue: 0.44, alpha: 1.0)
        wSlider.addTarget(self, action: #selector(walkSpeedSliderChanged(_:)), for: .valueChanged)
        panel.addSubview(wSlider)
        self.walkSpeedSlider = wSlider

        if TOTPAuthManager.shared.isRequired {
            let qrLockBtn = makeBarButton(
                frame: CGRect(x: 12, y: 176, width: pw - 24, height: 28),
                title: "🔒 แสดง QR / ล็อก 2FA ใหม่",
                bg: UIColor(red: 0.78, green: 0.46, blue: 0.08, alpha: 0.96)
            )
            qrLockBtn.addTarget(self, action: #selector(reopenQRAndLock2FA), for: .touchUpInside)
            panel.addSubview(qrLockBtn)
        }

        window.addSubview(panel)
        self.speedPanelView = panel
    }

    @objc private func reopenQRAndLock2FA() {
        speedPanelView?.removeFromSuperview()
        speedPanelView = nil
        onAimCancel?()
        stopAutoWalk()
        recenterCameraOnHero()
        if isEditMode {
            toggleEditMode()
        }
        TOTPAuthManager.shared.resetUnlock()
        userDismissedAuthModal = false
        authShowQRStep = true
        if let win = attachedWindow ?? EdgePanController.findGameWindow() {
            installFloatingToolbar(in: win, autoShowAuthModal: true)
        }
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

    @objc private func walkSpeedSliderChanged(_ sender: UISlider) {
        let val = CGFloat(Int(sender.value.rounded()))
        walkSpeedPtPerSec = min(max(150, val), 450)
        UserDefaults.standard.set(Double(walkSpeedPtPerSec), forKey: EdgePanController.walkSpeedKey)
        walkSpeedValueLabel?.text = "ระยะเดินคลิก 1 ครั้ง: \(Int(walkSpeedPtPerSec)) pt/s"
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
        hasCustomMinimapRect = false
        minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)
        cancelZonePct = defaultCancelZonePct
        hasCustomCancelZone = false
        UserDefaults.standard.removeObject(forKey: EdgePanController.minimapRectKey)
        UserDefaults.standard.removeObject(forKey: EdgePanController.cancelZoneKey)
        applyPanSpeed(defaultPanSpeed)
        edgeZonePt = defaultEdgeZonePt
        UserDefaults.standard.removeObject(forKey: EdgePanController.edgeZoneKey)
        walkSpeedPtPerSec = defaultWalkSpeedPtPerSec
        UserDefaults.standard.removeObject(forKey: EdgePanController.walkSpeedKey)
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
            stopAutoWalk()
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
        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        activeScreenBounds = metrics.bounds
        let safe = metrics.safeRect

        let overlay = UIView(frame: window.bounds)
        overlay.tag = EdgePanController.overlayTag
        overlay.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Hint bar + RESET button (Safe-Area aware)
        let barW = min(620, max(240, safe.width - 16))
        let hintY = max(36, safe.minY + 32)
        let hintWrap = UIView(frame: CGRect(x: safe.minX + (safe.width - barW) * 0.5, y: hintY, width: barW, height: 28))
        hintWrap.backgroundColor = UIColor.black.withAlphaComponent(0.82)
        hintWrap.layer.cornerRadius = 7

        let hint = UILabel(frame: CGRect(x: 10, y: 0, width: barW - 76, height: 28))
        hint.text = "ลากย้าย • ถ่าง/บีบนิ้วปรับขนาด • แตะปุ่มแก้คีย์/ขนาด • กด RESET คืนค่า"
        hint.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        hint.textColor = .white
        hint.adjustsFontSizeToFitWidth = true
        hint.minimumScaleFactor = 0.65
        hintWrap.addSubview(hint)

        let rstBtn = makeBarButton(frame: CGRect(x: barW - 60, y: 3, width: 54, height: 22), title: "RESET", bg: UIColor(red: 0.68, green: 0.18, blue: 0.18, alpha: 0.95))
        rstBtn.addTarget(self, action: #selector(handleResetAllInEdit), for: .touchUpInside)
        hintWrap.addSubview(rstBtn)
        overlay.addSubview(hintWrap)

        // Draggable + Pinch-Resizable Minimap Pan Region Box (Auto-scaled for any device unless manually adjusted)
        let mapFrame = currentMinimapFrame()
        let mapBox = UIView(frame: mapFrame)
        mapBox.backgroundColor = UIColor(red: 0.14, green: 0.55, blue: 0.95, alpha: 0.22)
        mapBox.layer.borderColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 0.95).cgColor
        mapBox.layer.borderWidth = 2
        mapBox.layer.cornerRadius = 6
        let mapLbl = UILabel(frame: CGRect(x: 3, y: 3, width: max(48, mapFrame.width - 6), height: 16))
        mapLbl.text = "MINIMAP PAN"
        mapLbl.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .bold)
        mapLbl.textColor = .white
        mapLbl.backgroundColor = UIColor(red: 0.08, green: 0.32, blue: 0.65, alpha: 0.85)
        mapLbl.textAlignment = .center
        mapLbl.adjustsFontSizeToFitWidth = true
        mapLbl.minimumScaleFactor = 0.6
        mapLbl.layer.cornerRadius = 4
        mapLbl.layer.masksToBounds = true
        mapLbl.autoresizingMask = [.flexibleWidth]
        mapBox.addSubview(mapLbl)
        let mapPan = UIPanGestureRecognizer(target: self, action: #selector(handleMinimapBoxPan(_:)))
        let mapPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleMinimapBoxPinch(_:)))
        mapBox.addGestureRecognizer(mapPan)
        mapBox.addGestureRecognizer(mapPinch)
        overlay.addSubview(mapBox)

        // Draggable Red CANCEL X Target (Auto-scaled for any device unless manually calibrated)
        let cancelSize = metrics.scaledDistance(54, min: 36, max: 64)
        let cancelPt = currentCancelScreenPoint()
        let cancelCircle = UIView(frame: CGRect(x: cancelPt.x - cancelSize * 0.5, y: cancelPt.y - cancelSize * 0.5, width: cancelSize, height: cancelSize))
        cancelCircle.backgroundColor = UIColor(red: 0.92, green: 0.16, blue: 0.16, alpha: 0.32)
        cancelCircle.layer.cornerRadius = cancelSize * 0.5
        cancelCircle.layer.borderWidth = 2
        cancelCircle.layer.borderColor = UIColor(red: 1.0, green: 0.35, blue: 0.30, alpha: 0.95).cgColor
        let cancelLbl = UILabel(frame: CGRect(x: 2, y: max(4, (cancelSize - 26) * 0.5), width: cancelSize - 4, height: 26))
        cancelLbl.text = "CANCEL\nX"
        cancelLbl.numberOfLines = 2
        cancelLbl.font = UIFont.monospacedSystemFont(ofSize: 9, weight: .bold)
        cancelLbl.textColor = .white
        cancelLbl.textAlignment = .center
        cancelLbl.adjustsFontSizeToFitWidth = true
        cancelLbl.minimumScaleFactor = 0.65
        cancelLbl.isUserInteractionEnabled = false
        cancelCircle.addSubview(cancelLbl)
        let cancelPan = UIPanGestureRecognizer(target: self, action: #selector(handleCancelZonePan(_:)))
        cancelCircle.addGestureRecognizer(cancelPan)
        overlay.addSubview(cancelCircle)

        // Draggable + Pinch-Resizable + Tappable Keybind Handles (Auto-anchored to Left/Center/Right Safe Area!)
        let items = bindingsProvider?() ?? []
        for item in items {
            let diameter = metrics.scaledDistance(item.radiusPt * 2.0, min: 26, max: 196)
            let pt = metrics.resolve(xPct: item.xPct, yPct: item.yPct, isDeviceCalibrated: item.isDeviceCalibrated)

            let handle = KeyHandleView(
                bindingId: item.id,
                radiusPt: item.radiusPt,
                frame: CGRect(x: pt.x - diameter * 0.5, y: pt.y - diameter * 0.5, width: diameter, height: diameter)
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
            handle.dotView = dot

            let lbl = UILabel(frame: CGRect(x: 2, y: max(2, diameter * 0.5 - 15), width: diameter - 4, height: 13))
            lbl.text = item.keyName
            lbl.font = UIFont.monospacedSystemFont(ofSize: max(8.5, 10.5 * metrics.uiScale), weight: .bold)
            lbl.textColor = .white
            lbl.textAlignment = .center
            lbl.adjustsFontSizeToFitWidth = true
            lbl.minimumScaleFactor = 0.6
            lbl.isUserInteractionEnabled = false
            handle.addSubview(lbl)
            handle.keyLabel = lbl

            if item.mode == .aimcast || item.mode == .quickcast || item.mode == .hold {
                let tagLbl = UILabel(frame: CGRect(x: 2, y: min(diameter - 12, diameter * 0.5 + 3), width: diameter - 4, height: 10))
                tagLbl.text = item.mode == .aimcast ? "AIM" : (item.mode == .quickcast ? "QCK" : "HLD")
                tagLbl.font = UIFont.monospacedSystemFont(ofSize: max(7, 8.5 * metrics.uiScale), weight: .bold)
                tagLbl.textColor = item.mode == .aimcast ? UIColor(red: 0.72, green: 0.94, blue: 1.0, alpha: 1.0) : UIColor(white: 0.9, alpha: 0.85)
                tagLbl.textAlignment = .center
                tagLbl.isUserInteractionEnabled = false
                handle.addSubview(tagLbl)
                handle.tagLabel = tagLbl
            }

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleKeyHandlePan(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleKeyHandlePinch(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleKeyHandleTap(_:)))
            tap.require(toFail: pan)
            handle.addGestureRecognizer(pan)
            handle.addGestureRecognizer(pinch)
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

    @objc private func handleKeyHandlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let handle = gesture.view as? KeyHandleView else { return }
        if gesture.state == .began {
            pinchStartRadiusPt = handle.currentRadiusPt
        } else if gesture.state == .changed || gesture.state == .ended {
            let nextRadius = min(max(14.0, (pinchStartRadiusPt * gesture.scale).rounded()), 96.0)
            handle.currentRadiusPt = nextRadius
            let metrics = currentScreenMetrics()
            let diameter = metrics.scaledDistance(nextRadius * 2.0, min: 26, max: 196)
            handle.applyDiameter(diameter, uiScale: metrics.uiScale)
            onBindingRadiusChanged?(handle.bindingId, nextRadius)
        }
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

        hasCustomMinimapRect = true
        minimapRectPct = CGRect(x: f.origin.x / w, y: f.origin.y / h, width: f.width / w, height: f.height / h)
        minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)
    }

    @objc private func handleMinimapBoxPinch(_ gesture: UIPinchGestureRecognizer) {
        guard let box = gesture.view, let superview = box.superview else { return }
        if gesture.state == .began {
            pinchStartMinimapSize = box.bounds.size
        } else if gesture.state == .changed || gesture.state == .ended {
            let sw = max(1, superview.bounds.width)
            let sh = max(1, superview.bounds.height)
            let nextW = min(max(52, pinchStartMinimapSize.width * gesture.scale), sw * 0.42)
            let nextH = min(max(52, pinchStartMinimapSize.height * gesture.scale), sh * 0.48)
            let c = box.center
            var f = CGRect(x: c.x - nextW * 0.5, y: c.y - nextH * 0.5, width: nextW, height: nextH)
            f.origin.x = min(max(0, f.origin.x), sw - f.width)
            f.origin.y = min(max(0, f.origin.y), sh - f.height)
            box.frame = f

            hasCustomMinimapRect = true
            minimapRectPct = CGRect(x: f.origin.x / sw, y: f.origin.y / sh, width: f.width / sw, height: f.height / sh)
            minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)
        }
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
        hasCustomCancelZone = true
        cancelZonePct = CGPoint(x: nx / w, y: ny / h)
    }

    // MARK: - In-Game Add / Edit / Resize / Delete Keybinding Modal (Safe-Area Responsive)
    private func openKeyModal(editing: KeyBinding?) {
        closeKeyModal()
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }

        modalEditingId = editing?.id
        modalSelectedHid = editing?.hidUsage ?? 8 // 'E'
        modalSelectedKeyName = editing?.keyName ?? "E"
        modalSelectedMode = editing?.mode ?? .aimcast
        modalSelectedRange = max(55, editing?.aimRangePt ?? 105)
        modalSelectedRadius = min(max(14, editing?.radiusPt ?? 28), 96)

        let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
        let safe = metrics.safeRect
        let mw = min(360, max(286, safe.width - 16))
        let mh = min(326, max(284, safe.height - 14))
        let compact = mh < 312
        let card = UIView(frame: CGRect(
            x: safe.minX + (safe.width - mw) * 0.5,
            y: safe.minY + (safe.height - mh) * 0.5,
            width: mw,
            height: mh
        ))
        card.tag = EdgePanController.overlayTag
        card.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 0.97)
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 1.5
        card.layer.borderColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 0.55).cgColor

        let titleLbl = UILabel(frame: CGRect(x: 14, y: 8, width: mw - 28, height: 18))
        titleLbl.text = editing == nil ? "เพิ่มปุ่ม Keymapping ใหม่ในเกม" : "แก้ไขปุ่ม: \(editing!.label)"
        titleLbl.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        titleLbl.textColor = .white
        titleLbl.adjustsFontSizeToFitWidth = true
        titleLbl.minimumScaleFactor = 0.75
        card.addSubview(titleLbl)

        let capY: CGFloat = compact ? 30 : 34
        let capBtn = UIButton(type: .system)
        capBtn.frame = CGRect(x: 14, y: capY, width: mw - 28, height: compact ? 28 : 32)
        capBtn.setTitle("ปุ่มที่เลือก: [ \(modalSelectedKeyName) ]  (แตะแล้วกดคีย์บอร์ด)", for: .normal)
        capBtn.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 11.5, weight: .bold)
        capBtn.titleLabel?.adjustsFontSizeToFitWidth = true
        capBtn.titleLabel?.minimumScaleFactor = 0.72
        capBtn.setTitleColor(.white, for: .normal)
        capBtn.backgroundColor = UIColor(red: 0.14, green: 0.18, blue: 0.26, alpha: 1.0)
        capBtn.layer.cornerRadius = 7
        capBtn.layer.borderWidth = 1
        capBtn.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        capBtn.addTarget(self, action: #selector(startModalKeyCapture), for: .touchUpInside)
        card.addSubview(capBtn)
        self.modalCaptureBtn = capBtn

        // Quick preset key chips (proportional width)
        let presets: [(String, Int)] = [("E", 8), ("D", 7), ("F", 9), ("Z", 29), ("X", 27), ("V", 25), ("M4", -4), ("M5", -5)]
        let chipGap: CGFloat = 3.5
        let chipW = floor((mw - 28 - chipGap * CGFloat(presets.count - 1)) / CGFloat(presets.count))
        let chipY: CGFloat = capY + (compact ? 33 : 38)
        for (idx, pair) in presets.enumerated() {
            let chip = UIButton(type: .system)
            chip.frame = CGRect(x: 14 + CGFloat(idx) * (chipW + chipGap), y: chipY, width: chipW, height: 22)
            chip.setTitle(pair.0, for: .normal)
            chip.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .bold)
            chip.setTitleColor(.white, for: .normal)
            chip.backgroundColor = UIColor(white: 0.18, alpha: 0.95)
            chip.layer.cornerRadius = 5
            chip.tag = pair.1 + 1000
            chip.addTarget(self, action: #selector(presetChipTapped(_:)), for: .touchUpInside)
            card.addSubview(chip)
        }

        // Mode picker label
        let modeLblY: CGFloat = chipY + (compact ? 26 : 30)
        let modeLbl = UILabel(frame: CGRect(x: 14, y: modeLblY, width: mw - 28, height: 14))
        modeLbl.text = "รูปแบบปุ่ม (AIM = กด 1 ครั้งเล็งตามเมาส์ + คลิกซ้ายปล่อย):"
        modeLbl.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        modeLbl.textColor = UIColor(white: 0.78, alpha: 1.0)
        modeLbl.adjustsFontSizeToFitWidth = true
        modeLbl.minimumScaleFactor = 0.72
        card.addSubview(modeLbl)

        modalModeButtons.removeAll()
        let modes: [(BindingTriggerMode, String)] = [
            (.tap, "TAP"),
            (.aimcast, "AIM (PC)"),
            (.quickcast, "QUICK"),
            (.hold, "HOLD")
        ]
        let btnW = (mw - 28 - 18) / 4.0
        let modeBtnY = modeLblY + 16
        for (idx, m) in modes.enumerated() {
            let b = UIButton(type: .system)
            b.frame = CGRect(x: 14 + CGFloat(idx) * (btnW + 6), y: modeBtnY, width: btnW, height: 26)
            b.setTitle(m.1, for: .normal)
            b.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .bold)
            b.setTitleColor(.white, for: .normal)
            b.layer.cornerRadius = 6
            b.tag = idx
            b.addTarget(self, action: #selector(modalModeTapped(_:)), for: .touchUpInside)
            card.addSubview(b)
            modalModeButtons[m.0] = b
        }
        refreshModalModeButtons()

        // Button Size Slider + Quick -/+ Stepper (14 - 96 pt)
        let szLblY = modeBtnY + (compact ? 31 : 35)
        let szLbl = UILabel(frame: CGRect(x: 14, y: szLblY, width: mw - 92, height: 16))
        szLbl.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        szLbl.textColor = UIColor(red: 0.35, green: 0.92, blue: 0.62, alpha: 1.0)
        szLbl.text = "ขนาดปุ่ม (Button Size): \(Int(modalSelectedRadius)) pt"
        card.addSubview(szLbl)
        self.modalRadiusLabel = szLbl

        let minusBtn = makeBarButton(frame: CGRect(x: mw - 72, y: szLblY - 2, width: 26, height: 20), title: "-", bg: UIColor(white: 0.22, alpha: 0.95))
        minusBtn.addTarget(self, action: #selector(modalRadiusMinusTapped), for: .touchUpInside)
        card.addSubview(minusBtn)

        let plusBtn = makeBarButton(frame: CGRect(x: mw - 40, y: szLblY - 2, width: 26, height: 20), title: "+", bg: UIColor(white: 0.22, alpha: 0.95))
        plusBtn.addTarget(self, action: #selector(modalRadiusPlusTapped), for: .touchUpInside)
        card.addSubview(plusBtn)

        let szSlider = UISlider(frame: CGRect(x: 14, y: szLblY + 18, width: mw - 28, height: 22))
        szSlider.minimumValue = 14
        szSlider.maximumValue = 96
        szSlider.value = Float(modalSelectedRadius)
        szSlider.minimumTrackTintColor = UIColor(red: 0.20, green: 0.82, blue: 0.50, alpha: 1.0)
        szSlider.addTarget(self, action: #selector(modalRadiusChanged(_:)), for: .valueChanged)
        card.addSubview(szSlider)
        self.modalRadiusSlider = szSlider

        // Aim Range Slider
        let rLblY = szLblY + (compact ? 42 : 46)
        let rLbl = UILabel(frame: CGRect(x: 14, y: rLblY, width: mw - 28, height: 16))
        rLbl.font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        rLbl.textColor = UIColor(red: 0.55, green: 0.88, blue: 1.0, alpha: 1.0)
        rLbl.text = "ระยะลากเล็งสกิล (Aim Range): \(Int(modalSelectedRange)) pt"
        card.addSubview(rLbl)
        self.modalRangeLabel = rLbl

        let rSlider = UISlider(frame: CGRect(x: 14, y: rLblY + 18, width: mw - 28, height: 22))
        rSlider.minimumValue = 55
        rSlider.maximumValue = 165
        rSlider.value = Float(modalSelectedRange)
        rSlider.minimumTrackTintColor = UIColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 1.0)
        rSlider.addTarget(self, action: #selector(modalRangeChanged(_:)), for: .valueChanged)
        card.addSubview(rSlider)
        self.modalRangeSlider = rSlider

        // Bottom Buttons
        let btnY = mh - 36
        let cancelW: CGFloat = 76
        let confirmW: CGFloat = 112
        let cancelBtn = makeBarButton(frame: CGRect(x: 14, y: btnY, width: cancelW, height: 28), title: "ยกเลิก", bg: UIColor(white: 0.24, alpha: 0.95))
        cancelBtn.addTarget(self, action: #selector(cancelKeyModalTapped), for: .touchUpInside)
        card.addSubview(cancelBtn)

        if editing != nil {
            let delW = max(68, mw - 28 - cancelW - confirmW - 14)
            let delBtn = makeBarButton(frame: CGRect(x: 14 + cancelW + 7, y: btnY, width: delW, height: 28), title: "ลบปุ่มนี้", bg: UIColor(red: 0.72, green: 0.16, blue: 0.16, alpha: 0.95))
            delBtn.addTarget(self, action: #selector(deleteKeyModalTapped), for: .touchUpInside)
            card.addSubview(delBtn)
        }

        let confirmBtn = makeBarButton(
            frame: CGRect(x: mw - 14 - confirmW, y: btnY, width: confirmW, height: 28),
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
        modalRadiusLabel = nil
        modalRadiusSlider = nil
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

    @objc private func modalRadiusChanged(_ sender: UISlider) {
        modalSelectedRadius = CGFloat(Int(sender.value.rounded()))
        modalRadiusLabel?.text = "ขนาดปุ่ม (Button Size): \(Int(modalSelectedRadius)) pt"
    }

    @objc private func modalRadiusMinusTapped() {
        modalSelectedRadius = max(14, modalSelectedRadius - 2)
        modalRadiusSlider?.value = Float(modalSelectedRadius)
        modalRadiusLabel?.text = "ขนาดปุ่ม (Button Size): \(Int(modalSelectedRadius)) pt"
    }

    @objc private func modalRadiusPlusTapped() {
        modalSelectedRadius = min(96, modalSelectedRadius + 2)
        modalRadiusSlider?.value = Float(modalSelectedRadius)
        modalRadiusLabel?.text = "ขนาดปุ่ม (Button Size): \(Int(modalSelectedRadius)) pt"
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
            onUpdateBindingMeta?(id, modalSelectedHid, modalSelectedKeyName, modalSelectedMode, modalSelectedRange, modalSelectedRadius)
        } else {
            onAddBinding?(modalSelectedHid, modalSelectedKeyName, modalSelectedMode, modalSelectedRange, modalSelectedRadius)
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
            let metrics = AdaptiveScreenMetrics.current(for: window, useReferenceSpace: false)
            let safe = metrics.safeRect
            let bw = min(548, max(220, safe.width - 16))
            let topY = max(36, safe.minY + 32)
            let wrap = UIView(frame: CGRect(x: safe.minX + (safe.width - bw) * 0.5, y: topY, width: bw, height: 28))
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
            banner.minimumScaleFactor = 0.68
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
        hasCustomCancelZone = true
        cancelZonePct = CGPoint(
            x: min(max(0.02, pt.x / w), 0.98),
            y: min(max(0.02, pt.y / h), 0.98)
        )
        saveZones()
        onAimCancel?()
    }

    private func isPointOverOverlayUI(_ pt: CGPoint) -> Bool {
        if let auth = authModalView, !auth.isHidden {
            return true
        }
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

    private func currentMinimapFrame() -> CGRect {
        let metrics = currentScreenMetrics()
        if hasCustomMinimapRect {
            let w = metrics.bounds.width
            let h = metrics.bounds.height
            return CGRect(
                x: w * minimapRectPct.origin.x,
                y: h * minimapRectPct.origin.y,
                width: w * minimapRectPct.width,
                height: h * minimapRectPct.height
            )
        }
        return metrics.projectLeftRect(refRect: defaultMinimapRectPct)
    }

    private func isPointOverMinimap(_ pt: CGPoint) -> Bool {
        return currentMinimapFrame().insetBy(dx: -8, dy: -8).contains(pt)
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
        let isWalkMarker = (fingerId == 98)
        let size: CGFloat = isCancel ? 40 : (isWalkMarker ? 30 : (fingerId == 1 ? 16 : 28))
        let ring = UIView(frame: CGRect(x: x - size * 0.5, y: y - size * 0.5, width: size, height: size))
        ring.tag = EdgePanController.overlayTag
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = size * 0.5
        ring.layer.borderWidth = (isCancel || isWalkMarker) ? 2.5 : 2
        let color: UIColor = isCancel
            ? UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0)
            : (isWalkMarker
                ? UIColor(red: 0.22, green: 0.96, blue: 0.48, alpha: 1.0)
                : (fingerId == 1 ? .cyan : (fingerId == 8 ? UIColor(red: 0.25, green: 0.78, blue: 1.0, alpha: 1.0) : .green)))
        ring.layer.borderColor = color.cgColor
        ring.backgroundColor = color.withAlphaComponent(isCancel ? 0.32 : (isWalkMarker ? 0.18 : 0.24))
        window.addSubview(ring)

        UIView.animate(withDuration: isCancel ? 0.34 : (isWalkMarker ? 0.28 : 0.18), animations: {
            ring.transform = isWalkMarker
                ? CGAffineTransform(scaleX: 0.55, y: 0.55)
                : CGAffineTransform(scaleX: 1.38, y: 1.38)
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
            let effEdge = currentScreenMetrics().scaledDistance(edgeZonePt, min: 10, max: 68)
            let nearEdge =
                currentVirtualCursor.x <= effEdge + 16 ||
                currentVirtualCursor.x >= activeScreenBounds.width - (effEdge + 16) ||
                currentVirtualCursor.y <= effEdge + 16 ||
                currentVirtualCursor.y >= activeScreenBounds.height - (effEdge + 16)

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
                        dxLocal: (CGFloat(deltaX) / max(1, self.activeScreenBounds.width)) * 1.85 * sign,
                        dyLocal: (CGFloat(-deltaY) / max(1, self.activeScreenBounds.height)) * 1.75 * sign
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

        // Left-Click confirms & casts active PC Aim-Cast skill, finishes Cancel-X calibration,
        // and cleanly cancels held Minimap pan so clicking the battlefield NEVER triggers a Minimap Attack Ping!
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
                    return
                }
                if self.isMinimapFingerHeld && !self.isPointOverMinimap(pt) {
                    self.cancelMinimapHoldSilently()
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
                let pt = self.currentVirtualCursor
                if self.isPointOverOverlayUI(pt) { return }

                // PC Dota 2 behavior: Right-Click while aiming cancels the skill cleanly!
                if pressed && (self.isAimingProvider?() ?? false) {
                    self.isCalibratingCancelZone = false
                    self.onAimCancel?()
                    return
                }
                guard true else { return }
                if pressed {
                    self.handleRightClickWalkDown(at: pt)
                } else if self.isRightClickMoveHeld {
                    let heldSec = CACurrentMediaTime() - self.rightClickDownTime
                    self.isRightClickMoveHeld = false
                    // Single quick click (< 0.30s) -> keep auto-walking to destination!
                    // Held drag (>= 0.30s) -> stop immediately upon releasing button!
                    if heldSec >= 0.30 {
                        self.stopAutoWalk()
                    }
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

    private func ensureMinimapClickGuard() {
        guard let window = attachedWindow ?? EdgePanController.findGameWindow() else { return }
        if let existing = minimapClickGuardView {
            existing.frame = window.bounds
            if existing.superview !== window {
                if let toolbar = toolbarContainer, toolbar.superview === window {
                    window.insertSubview(existing, belowSubview: toolbar)
                } else {
                    window.addSubview(existing)
                }
            }
            return
        }

        let guardView = MinimapClickGuardView(frame: window.bounds)
        guardView.tag = EdgePanController.overlayTag
        guardView.backgroundColor = .clear
        guardView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        guardView.isGameplayActiveProvider = { [weak self] in
            self?.isGameplayInputActive ?? false
        }
        guardView.isMinimapActiveProvider = { [weak self] in
            self?.isMinimapFingerHeld ?? false
        }
        guardView.swallowAllUntilProvider = { [weak self] in
            self?.swallowClicksUntil ?? 0
        }
        guardView.minimapFrameProvider = { [weak self] in
            self?.currentMinimapFrame() ?? .zero
        }
        guardView.onBattlefieldClick = { [weak self] pt, isRightClick in
            guard let self = self else { return }
            self.currentVirtualCursor = pt
            if self.isMinimapFingerHeld {
                self.cancelMinimapHoldSilently()
            }
            if isRightClick && true && self.isGameplayInputActive {
                if (CACurrentMediaTime() - self.rightClickDownTime) > 0.04 {
                    self.handleRightClickWalkDown(at: pt, delayMs: 28)
                }
            }
        }
        if let toolbar = toolbarContainer, toolbar.superview === window {
            window.insertSubview(guardView, belowSubview: toolbar)
        } else {
            window.addSubview(guardView)
        }
        self.minimapClickGuardView = guardView
    }

    private func cancelMinimapHoldSilently() {
        minimapBreakoutToken += 1
        if isMinimapFingerHeld {
            // 1) Move touch off-screen (-999,-999) + UITouchPhaseCancelled so Unity NEVER fires OnPointerClick (Attack Ping!)
            // 2) Keep click guard active for 160ms so any in-flight physical mouse touchesEnded cannot leak into the game!
            touchBridge?.cancelTouch(fingerId: 1)
            isMinimapFingerHeld = false
            isCameraPanning = false
            let now = CACurrentMediaTime()
            lastMinimapCancelTime = now
            swallowClicksUntil = now + 0.16
        }
    }

    @objc public func recenterCameraOnHero() {
        cancelMinimapHoldSilently()
        minimapCursorLocal = CGPoint(x: 0.5, y: 0.5)
        if isCameraPanning {
            endRightDragCamera()
        }
        smoothedVel = .zero
        onPanDirectionChanged?("F1: รีเซ็ตมุมกล้องกลับฮีโร่แล้ว")
    }

    private func advanceMinimapPan(dxLocal: CGFloat, dyLocal: CGFloat) {
        minimapCursorLocal.x = min(max(0.08, minimapCursorLocal.x + dxLocal), 0.92)
        minimapCursorLocal.y = min(max(0.08, minimapCursorLocal.y + dyLocal), 0.92)

        let mapFrame = currentMinimapFrame()
        let px = Double(mapFrame.minX + minimapCursorLocal.x * mapFrame.width)
        let py = Double(mapFrame.minY + minimapCursorLocal.y * mapFrame.height)

        if !isMinimapFingerHeld {
            isMinimapFingerHeld = true
            isCameraPanning = true
            ensureMinimapClickGuard()
            minimapBreakoutToken += 1
            let token = minimapBreakoutToken

            // Immediately break past Unity's 10px pixelDragThreshold so even a brief edge brush
            // becomes dragging=true (eligibleForClick=false) and NEVER triggers a Minimap Attack Ping!
            let breakoutOffset = (px + 14.0 <= Double(mapFrame.maxX - 3.0)) ? 14.0 : -14.0
            let breakoutX = min(max(Double(mapFrame.minX + 3.0), px + breakoutOffset), Double(mapFrame.maxX - 3.0))
            touchBridge?.beginTouch(fingerId: 1, x: px, y: py)
            touchBridge?.moveTouch(fingerId: 1, x: breakoutX, y: py)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak self] in
                guard let self = self, self.isMinimapFingerHeld, self.minimapBreakoutToken == token else { return }
                let mf = self.currentMinimapFrame()
                let curX = Double(mf.minX + self.minimapCursorLocal.x * mf.width)
                let curY = Double(mf.minY + self.minimapCursorLocal.y * mf.height)
                self.touchBridge?.moveTouch(fingerId: 1, x: curX, y: curY)
            }
        } else {
            touchBridge?.moveTouch(fingerId: 1, x: px, y: py)
        }
    }

    @objc private func stepFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastStepTime > 0 ? min(max(CGFloat(now - lastStepTime), 1.0 / 120.0), 1.0 / 24.0) : (1.0 / 60.0)
        lastStepTime = now

        // Auto-detect orientation changes, Stage Manager, Split View, Unity window swaps, or overlays buried behind Unity views!
        if let win = EdgePanController.findGameWindow() ?? attachedWindow {
            let liveMetrics = AdaptiveScreenMetrics.current(for: win, useReferenceSpace: false)
            if attachedWindow !== win || liveMetrics.layoutSignature != lastLayoutSignature {
                relayoutOverlaysForCurrentWindow()
            } else if showFloatingToggle && (now - lastOverlayZCheckTime) >= 0.45 {
                lastOverlayZCheckTime = now
                if !TOTPAuthManager.shared.isUnlocked {
                    if toolbarContainer?.superview !== win {
                        installFloatingToolbar(in: win, autoShowAuthModal: !userDismissedAuthModal)
                    } else if let tb = toolbarContainer {
                        win.bringSubviewToFront(tb)
                    }
                    if let modal = authModalView {
                        if modal.superview !== win {
                            showAuthLockModal(in: win, preserveCode: true)
                        } else {
                            win.bringSubviewToFront(modal)
                        }
                    } else if !userDismissedAuthModal {
                        showAuthLockModal(in: win)
                    }
                } else {
                    if toolbarContainer?.superview !== win {
                        installFloatingToolbar(in: win, autoShowAuthModal: false)
                    } else if let tb = toolbarContainer {
                        win.bringSubviewToFront(tb)
                    }
                    if let sp = speedPanelView, sp.superview === win {
                        win.bringSubviewToFront(sp)
                    }
                    if let km = keyModalView, km.superview === win {
                        win.bringSubviewToFront(km)
                    }
                }
            }
        }

        // Automatically stop 1-click hero walk right when hero arrives at clicked destination!
        if isAutoWalking && !isRightClickMoveHeld && CACurrentMediaTime() >= autoWalkEndTime {
            stopAutoWalk()
        }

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

        let metrics = currentScreenMetrics()
        let effEdge = metrics.scaledDistance(edgeZonePt, min: 10, max: 68)
        let w = activeScreenBounds.width
        let h = activeScreenBounds.height
        var targetVx: CGFloat = 0
        var targetVy: CGFloat = 0

        if currentVirtualCursor.x <= effEdge {
            targetVx = -normalizedEdgeIntensity(effEdge - currentVirtualCursor.x, edgeWidth: effEdge)
        } else if currentVirtualCursor.x >= w - effEdge {
            targetVx = normalizedEdgeIntensity(currentVirtualCursor.x - (w - effEdge), edgeWidth: effEdge)
        }

        if currentVirtualCursor.y <= effEdge {
            targetVy = -normalizedEdgeIntensity(effEdge - currentVirtualCursor.y, edgeWidth: effEdge)
        } else if currentVirtualCursor.y >= h - effEdge {
            targetVy = normalizedEdgeIntensity(currentVirtualCursor.y - (h - effEdge), edgeWidth: effEdge)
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
                let mapSpeed = panSpeed * 0.355
                advanceMinimapPan(dxLocal: smoothedVel.x * mapSpeed * dt, dyLocal: smoothedVel.y * mapSpeed * dt)
            } else {
                if isReanchoring { return }
                if !isCameraPanning {
                    beginRightDragCamera()
                }
                let ptsPerSec = panSpeed * 175.0 * metrics.uiScale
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

    private func normalizedEdgeIntensity(_ depth: CGFloat, edgeWidth: CGFloat) -> CGFloat {
        let t = min(max(depth / max(edgeWidth, 1), 0), 1)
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

        let metrics = currentScreenMetrics()
        let out = metrics.bounds
        let anchor = currentRightDragAnchor()
        let proposedX = anchor.x + activeDragOffset.x
        let proposedY = anchor.y + activeDragOffset.y

        let outOfSafeBox =
            proposedX < out.width * 0.54 ||
            proposedX > out.width * 0.88 ||
            proposedY < out.height * 0.16 ||
            proposedY > out.height * 0.58
        let dist = hypot(activeDragOffset.x, activeDragOffset.y)
        let effMaxDrag = metrics.scaledDistance(maxDragRadiusPt, min: 48, max: 125)

        if dist >= effMaxDrag || outOfSafeBox {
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

    private func currentJoystickScreenCenter() -> CGPoint {
        if let pt = joystickScreenPointProvider?() {
            return pt
        }
        let metrics = currentScreenMetrics()
        let pct = joystickCenterPctProvider?() ?? CGPoint(x: defaultJoyXPct, y: defaultJoyYPct)
        return metrics.project(refPct: pct)
    }

    private func beginRightClickJoystick() {
        let joy = currentJoystickScreenCenter()
        isJoystickFingerActive = true
        touchBridge?.beginTouch(fingerId: 2, x: Double(joy.x), y: Double(joy.y))
    }

    private func pushJoystick(angle: CGFloat) {
        let metrics = currentScreenMetrics()
        let joy = currentJoystickScreenCenter()
        let effJoyRadius = metrics.scaledDistance(joystickRadiusPt, min: 34, max: 96)
        let targetX = Double(joy.x + cos(angle) * effJoyRadius * 0.88)
        let targetY = Double(joy.y + sin(angle) * effJoyRadius * 0.88)
        touchBridge?.moveTouch(fingerId: 2, x: targetX, y: targetY)
    }

    private func updateRightClickJoystickVector() {
        let heroCenter = CGPoint(x: activeScreenBounds.width * 0.50, y: activeScreenBounds.height * 0.48)
        let dx = currentVirtualCursor.x - heroCenter.x
        let dy = currentVirtualCursor.y - heroCenter.y
        let angle = atan2(dy, dx)
        autoWalkAngle = angle
        if !isJoystickFingerActive {
            beginRightClickJoystick()
        }
        pushJoystick(angle: angle)
    }

    private func handleRightClickWalkDown(at pt: CGPoint, delayMs: Int = 0) {
        rightClickDownTime = CACurrentMediaTime()
        isRightClickMoveHeld = true

        var neededDelay = delayMs
        if isMinimapFingerHeld {
            cancelMinimapHoldSilently()
            neededDelay = max(neededDelay, 28)
        } else if (CACurrentMediaTime() - lastMinimapCancelTime) < 0.04 {
            neededDelay = max(neededDelay, 28)
        }

        if neededDelay > 0 {
            walkSessionToken += 1
            let token = walkSessionToken
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(neededDelay)) { [weak self] in
                guard let self = self, self.walkSessionToken == token, self.isGameplayInputActive else { return }
                self.beginOrUpdateClickWalk(toward: pt)
            }
        } else {
            beginOrUpdateClickWalk(toward: pt)
        }
    }

    private func beginOrUpdateClickWalk(toward pt: CGPoint) {
        let metrics = currentScreenMetrics()
        let heroCenter = CGPoint(x: activeScreenBounds.width * 0.50, y: activeScreenBounds.height * 0.48)
        let dx = pt.x - heroCenter.x
        let dy = pt.y - heroCenter.y
        let dist = hypot(dx, dy)
        let minStopDist = metrics.scaledDistance(18, min: 10, max: 24)

        if dist < minStopDist {
            stopAutoWalk()
            return
        }

        let angle = atan2(dy, dx)
        let effWalkSpeed = max(95, walkSpeedPtPerSec * metrics.uiScale)
        let duration = min(max(Double(dist / effWalkSpeed), 0.15), 2.85)
        autoWalkAngle = angle
        autoWalkEndTime = CACurrentMediaTime() + duration
        isAutoWalking = true
        walkSessionToken += 1
        let token = walkSessionToken

        NotificationCenter.default.post(
            name: Notification.Name("Dota2M4TouchBegan"),
            object: nil,
            userInfo: ["fingerId": 98, "x": pt.x, "y": pt.y]
        )

        if !isJoystickFingerActive {
            beginRightClickJoystick()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak self] in
                guard let self = self, self.walkSessionToken == token, self.isJoystickFingerActive else { return }
                self.pushJoystick(angle: angle)
            }
        } else {
            pushJoystick(angle: angle)
        }
    }

    @objc public func stopAutoWalk() {
        walkSessionToken += 1
        isAutoWalking = false
        isRightClickMoveHeld = false
        if isJoystickFingerActive {
            isJoystickFingerActive = false
            touchBridge?.endTouch(fingerId: 2)
        }
    }
}
