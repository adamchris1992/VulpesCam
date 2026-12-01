import AVFoundation
import Foundation

/// Shutter speed representation supporting 1/8000s through 30s plus Bulb mode.
public enum ShutterSpeed: Equatable, Hashable, Sendable, Codable {
    /// Fixed exposure duration in seconds, clamped to [1/8000, 30.0].
    case seconds(Double)
    /// User-controlled Bulb exposure (open until shutter release / stop).
    case bulb

    public static let minSeconds: Double = 1.0 / 8000.0
    public static let maxSeconds: Double = 30.0

    public static func clamped(_ value: Double) -> ShutterSpeed {
        .seconds(min(max(value, minSeconds), maxSeconds))
    }

    public var isBulb: Bool {
        if case .bulb = self { return true }
        return false
    }

    public var durationSeconds: Double? {
        switch self {
        case .seconds(let s): return min(max(s, Self.minSeconds), Self.maxSeconds)
        case .bulb: return nil
        }
    }

    public var cmTime: CMTime {
        switch self {
        case .seconds(let s):
            let clamped = min(max(s, Self.minSeconds), Self.maxSeconds)
            return CMTime(seconds: clamped, preferredTimescale: 1_000_000)
        case .bulb:
            return CMTime(seconds: Self.maxSeconds, preferredTimescale: 1_000_000)
        }
    }

    /// Standard photographic shutter stops from 1/8000s to 30s.
    public static let standardStops: [ShutterSpeed] = [
        .seconds(1.0 / 8000.0),
        .seconds(1.0 / 4000.0),
        .seconds(1.0 / 2000.0),
        .seconds(1.0 / 1000.0),
        .seconds(1.0 / 500.0),
        .seconds(1.0 / 250.0),
        .seconds(1.0 / 125.0),
        .seconds(1.0 / 60.0),
        .seconds(1.0 / 30.0),
        .seconds(1.0 / 15.0),
        .seconds(1.0 / 8.0),
        .seconds(1.0 / 4.0),
        .seconds(1.0 / 2.0),
        .seconds(1.0),
        .seconds(2.0),
        .seconds(4.0),
        .seconds(8.0),
        .seconds(15.0),
        .seconds(30.0),
        .bulb
    ]

    /// Computes shutter speed from cinema shutter angle (e.g. 180°) and frame rate.
    public static func fromShutterAngle(_ degrees: Double, fps: Double) -> ShutterSpeed {
        let safeFPS = max(fps, 1.0)
        let safeAngle = min(max(degrees, 11.25), 360.0)
        let seconds = safeAngle / (360.0 * safeFPS)
        return .clamped(seconds)
    }

    public var displayString: String {
        switch self {
        case .bulb:
            return "BULB"
        case .seconds(let s):
            if s < 0.3 {
                let denom = Int((1.0 / s).rounded())
                return "1/\(max(denom, 1))s"
            } else if s < 10.0 {
                return String(format: "%.1fs", s)
            } else {
                return "\(Int(s.rounded()))s"
            }
        }
    }

    public var compactFractionString: String {
        switch self {
        case .bulb:
            return "BULB"
        case .seconds(let s):
            if s < 0.3 {
                let denom = Int((1.0 / s).rounded())
                return "1/\(max(denom, 1))"
            } else {
                return String(format: "%.1fs", s)
            }
        }
    }
}

/// Interactive parameter tabs for the Photo Mode bottom thumb-wheel deck.
public enum ManualParameter: String, CaseIterable, Identifiable, Sendable {
    case ev = "EV"
    case shutter = "SHUTTER"
    case iso = "ISO"
    case wb = "WB"
    case focus = "FOCUS"

    public var id: String { rawValue }
}

/// Complete manual exposure, white balance, and focus state for the sensor engine.
public struct ExposureSettings: Equatable, Sendable, Codable {
    public static let minISO: Float = 25.0
    public static let maxISO: Float = 12800.0
    public static let minKelvin: Float = 2000.0
    public static let maxKelvin: Float = 10000.0
    public static let minTint: Float = -150.0
    public static let maxTint: Float = 150.0
    public static let minFocus: Float = 0.0
    public static let maxFocus: Float = 1.0
    public static let minEVBias: Float = -3.0
    public static let maxEVBias: Float = 3.0

    /// Native base ISOs for iPhone Pro sensors (marked with `*` in Cinema HUD).
    public static let nativeBaseISOs: [Float] = [50, 100, 400, 800, 1600]

    public static func isNativeBaseISO(_ iso: Float) -> Bool {
        nativeBaseISOs.contains { abs($0 - iso) < 3.0 }
    }

    public var evBias: Float = 0.0
    public var isManualExposure: Bool = false
    public var shutterSpeed: ShutterSpeed = .seconds(1.0 / 125.0)
    public var iso: Float = 100.0

    public var isShutterAngleLocked: Bool = true
    public var shutterAngleDegrees: Double = 180.0

    public var isManualWhiteBalance: Bool = false
    public var whiteBalanceKelvin: Float = 5600.0
    public var whiteBalanceTint: Float = 0.0

    public var isManualFocus: Bool = false
    /// Normalized lens position from 0.0 (nearest) to 1.0 (infinity).
    public var focusPosition: Float = 0.5

    /// Whether any manual sensor override is active (requires a physical sensor rather than virtual multi-camera).
    public var requiresPhysicalSensor: Bool {
        isManualExposure || isManualWhiteBalance || isManualFocus
    }

    public init() {}

    public mutating func clampAll() {
        if case .seconds(let s) = shutterSpeed {
            shutterSpeed = .clamped(s)
        }
        evBias = Self.clamp(evBias, min: Self.minEVBias, max: Self.maxEVBias)
        iso = Self.clamp(iso, min: Self.minISO, max: Self.maxISO)
        shutterAngleDegrees = Swift.min(Swift.max(shutterAngleDegrees, 11.25), 360.0)
        whiteBalanceKelvin = Self.clamp(whiteBalanceKelvin, min: Self.minKelvin, max: Self.maxKelvin)
        whiteBalanceTint = Self.clamp(whiteBalanceTint, min: Self.minTint, max: Self.maxTint)
        focusPosition = Self.clamp(focusPosition, min: Self.minFocus, max: Self.maxFocus)
    }

    public static func clamp(_ value: Float, min minVal: Float, max maxVal: Float) -> Float {
        Swift.min(Swift.max(value, minVal), maxVal)
    }
}
