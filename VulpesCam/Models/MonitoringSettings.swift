import Foundation
import SwiftUI

public enum FocusPeakingColor: String, CaseIterable, Identifiable, Sendable, Codable {
    case red = "Red"
    case green = "Green"
    case cyan = "Cyan"
    case yellow = "Yellow"

    public var id: String { rawValue }

    public var rgb: SIMD3<Float> {
        switch self {
        case .red: return SIMD3<Float>(1.0, 0.18, 0.18)
        case .green: return SIMD3<Float>(0.18, 1.0, 0.35)
        case .cyan: return SIMD3<Float>(0.15, 0.92, 1.0)
        case .yellow: return SIMD3<Float>(1.0, 0.85, 0.05)
        }
    }

    public var swiftUIColor: Color {
        switch self {
        case .red: return .red
        case .green: return .green
        case .cyan: return .cyan
        case .yellow: return .yellow
        }
    }
}

public enum CompositionGuide: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "Off"
    case ruleOfThirds = "Thirds"
    case goldenRatio = "Golden"
    case crosshair = "Crosshair"

    public var id: String { rawValue }
}

public enum AspectRatioMatte: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "Off"
    case scope239 = "2.39:1"
    case cinema185 = "1.85:1"
    case academy43 = "4:3"
    case vertical916 = "9:16"

    public var id: String { rawValue }

    /// Width / Height ratio in landscape orientation (inverted automatically for portrait).
    public var ratio: CGFloat? {
        switch self {
        case .none: return nil
        case .scope239: return 2.39
        case .cinema185: return 1.85
        case .academy43: return 4.0 / 3.0
        case .vertical916: return 9.0 / 16.0
        }
    }
}

public enum ColorProfile: String, CaseIterable, Identifiable, Sendable, Codable {
    case standard = "Rec.709"
    case appleLog = "Apple Log"

    public var id: String { rawValue }
}

public enum LUTApplicationMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case monitorOnly = "Monitor Only"
    case bakeIntoCapture = "Bake Look"

    public var id: String { rawValue }
}

public enum AnamorphicDesqueeze: String, CaseIterable, Identifiable, Sendable, Codable {
    case none = "1.0x"
    case x133 = "1.33x"
    case x155 = "1.55x"

    public var id: String { rawValue }

    public var factor: CGFloat {
        switch self {
        case .none: return 1.0
        case .x133: return 1.33
        case .x155: return 1.55
        }
    }
}

/// Unified Stage 3 GPU monitoring, color science, and accessory profile state.
public struct MonitoringSettings: Equatable, Sendable, Codable {
    // GPU Assist Overlays
    public var focusPeakingEnabled: Bool = false
    public var focusPeakingColor: FocusPeakingColor = .red
    public var focusPeakingSensitivity: Float = 0.55

    public var falseColorEnabled: Bool = false
    public var zebrasEnabled: Bool = false
    public var zebraSkinThreshold: Float = 0.70
    public var zebraHighlightThreshold: Float = 0.95

    // Composition & Level Guides
    public var compositionGuide: CompositionGuide = .none
    public var horizonLevelEnabled: Bool = false
    public var aspectMatte: AspectRatioMatte = .none

    // Color Science, Log & 3D LUTs
    public var colorProfile: ColorProfile = .standard
    public var activeLUTName: String? = nil
    public var lutApplicationMode: LUTApplicationMode = .monitorOnly
    public var halationEnabled: Bool = false
    public var halationIntensity: Float = 0.35
    public var filmGrainEnabled: Bool = false
    public var filmGrainIntensity: Float = 0.25

    // Accessory Lens Profile
    public var anamorphicDesqueeze: AnamorphicDesqueeze = .none
    public var customLensLabel: String = ""

    public init() {}
}
