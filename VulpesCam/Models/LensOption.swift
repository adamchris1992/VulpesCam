import AVFoundation
import Foundation

/// Macro behavior mode:
/// - `auto`: Allows iOS automatic macro switching on virtual multi-camera when in auto-exposure.
/// - `on`: Explicitly engages the ultra-wide macro lens for close-up shooting.
/// - `off`: Macro Lock — pins the selected physical lens so iOS never auto-switches to ultra-wide.
public enum MacroMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case auto = "Auto"
    case on = "On"
    case off = "Off"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .auto: return "A"
        case .on: return "ON"
        case .off: return "OFF"
        }
    }
}

/// Explicit physical lens & focal-length presets for VulpesCam.
/// Maps user-facing zoom/focal labels to physical `AVCaptureDevice.DeviceType`
/// and sensor crop zoom factors without relying on virtual auto-switching.
public enum LensOption: String, CaseIterable, Identifiable, Sendable, Codable {
    case ultraWide = "0.5x"
    case wide24 = "1x"
    case wide28 = "1.2x"
    case wide35 = "1.5x"
    case wide48 = "2x"
    case tele120 = "5x"

    public var id: String { rawValue }

    /// Equivalent 35mm focal length in millimeters.
    public var focalLengthMM: Int {
        switch self {
        case .ultraWide: return 13
        case .wide24: return 24
        case .wide28: return 28
        case .wide35: return 35
        case .wide48: return 48
        case .tele120: return 120
        }
    }

    public var focalLengthLabel: String {
        "\(focalLengthMM)mm"
    }

    /// Physical camera device type backing this focal length.
    public var physicalDeviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide:
            return .builtInUltraWideCamera
        case .wide24, .wide28, .wide35, .wide48:
            return .builtInWideAngleCamera
        case .tele120:
            return .builtInTelephotoCamera
        }
    }

    /// Optical or in-sensor crop zoom factor applied on the target physical device.
    /// For 28mm, 35mm, and 48mm on the 24mm main sensor, this applies exact focal-length crop.
    public var deviceZoomFactor: CGFloat {
        switch self {
        case .ultraWide:
            return 1.0
        case .wide24:
            return 1.0
        case .wide28:
            return 28.0 / 24.0
        case .wide35:
            return 35.0 / 24.0
        case .wide48:
            return 2.0
        case .tele120:
            return 1.0
        }
    }

    /// Fallback zoom factor on the main 24mm wide camera if the device lacks a physical 5x telephoto
    /// or ultra-wide sensor (e.g., non-Pro or older hardware).
    public var wideFallbackZoomFactor: CGFloat {
        switch self {
        case .ultraWide: return 1.0
        case .wide24: return 1.0
        case .wide28: return 28.0 / 24.0
        case .wide35: return 35.0 / 24.0
        case .wide48: return 2.0
        case .tele120: return 5.0
        }
    }
}
