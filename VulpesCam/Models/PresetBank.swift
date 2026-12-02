import Foundation

/// Custom shooting bank identifiers accessible from the top status bar.
public enum PresetBankID: String, CaseIterable, Identifiable, Sendable, Codable {
    case c1 = "C1"
    case c2 = "C2"
    case c3 = "C3"

    public var id: String { rawValue }

    public var defaultTitle: String {
        switch self {
        case .c1: return "Street"
        case .c2: return "Night Handheld"
        case .c3: return "Cinema Log"
        }
    }
}

/// Complete camera configuration snapshot for C1 / C2 / C3 rapid recall.
public struct ShootingPreset: Equatable, Sendable, Codable, Identifiable {
    public var id: PresetBankID
    public var name: String
    public var captureMode: CaptureMode
    public var photoFormatKind: PhotoFormatKind
    public var photoResolution: PhotoResolution
    public var videoCodecPreset: VideoCodecPreset
    public var videoFrameRate: VideoFrameRate
    public var exposure: ExposureSettings
    /// Optional Auto-ISO ceiling (e.g., 1600 for C1 Street).
    public var isoCeiling: Float?
    /// Enables optical/electronic anti-shake stabilization for handheld low light.
    public var antiShakeShutter: Bool
    /// Optional minimum shutter speed floor in seconds (e.g., 1/15s for C2 Night Handheld).
    public var shutterFloorSeconds: Double?
    public var selectedLens: LensOption
    public var macroMode: MacroMode
    public var monitoring: MonitoringSettings

    public init(
        id: PresetBankID,
        name: String,
        captureMode: CaptureMode,
        photoFormatKind: PhotoFormatKind,
        photoResolution: PhotoResolution,
        videoCodecPreset: VideoCodecPreset,
        videoFrameRate: VideoFrameRate,
        exposure: ExposureSettings,
        isoCeiling: Float? = nil,
        antiShakeShutter: Bool = false,
        shutterFloorSeconds: Double? = nil,
        selectedLens: LensOption = .wide24,
        macroMode: MacroMode = .auto,
        monitoring: MonitoringSettings = MonitoringSettings()
    ) {
        self.id = id
        self.name = name
        self.captureMode = captureMode
        self.photoFormatKind = photoFormatKind
        self.photoResolution = photoResolution
        self.videoCodecPreset = videoCodecPreset
        self.videoFrameRate = videoFrameRate
        self.exposure = exposure
        self.isoCeiling = isoCeiling
        self.antiShakeShutter = antiShakeShutter
        self.shutterFloorSeconds = shutterFloorSeconds
        self.selectedLens = selectedLens
        self.macroMode = macroMode
        self.monitoring = monitoring
    }

    public static func factoryDefault(for bank: PresetBankID) -> ShootingPreset {
        switch bank {
        case .c1:
            // C1 (Street): 1/500s, Auto ISO capped at 1600, Process Zero RAW, Zone Focus locked at ~2.0m
            var exp = ExposureSettings()
            exp.isManualExposure = true
            exp.shutterSpeed = .seconds(1.0 / 500.0)
            exp.iso = 400
            exp.isManualFocus = true
            exp.focusPosition = 0.65 // ~2.0m zone focus
            return ShootingPreset(
                id: .c1,
                name: "Street",
                captureMode: .photo,
                photoFormatKind: .p0RAW,
                photoResolution: .mp12,
                videoCodecPreset: .hevc10Bit,
                videoFrameRate: .fps24,
                exposure: exp,
                isoCeiling: 1600,
                antiShakeShutter: false,
                shutterFloorSeconds: nil,
                selectedLens: .wide35,
                macroMode: .off,
                monitoring: MonitoringSettings()
            )

        case .c2:
            // C2 (Night Handheld): Anti-Shake Shutter enabled, 48MP ProRAW, 1/15s shutter floor
            var exp = ExposureSettings()
            exp.isManualExposure = true
            exp.shutterSpeed = .seconds(1.0 / 15.0)
            exp.iso = 800
            return ShootingPreset(
                id: .c2,
                name: "Night Handheld",
                captureMode: .photo,
                photoFormatKind: .proRAW,
                photoResolution: .mp48,
                videoCodecPreset: .hevc10Bit,
                videoFrameRate: .fps24,
                exposure: exp,
                isoCeiling: nil,
                antiShakeShutter: true,
                shutterFloorSeconds: 1.0 / 15.0,
                selectedLens: .wide24,
                macroMode: .off,
                monitoring: MonitoringSettings()
            )

        case .c3:
            // C3 (Cinema Log): 24fps, 180° shutter angle, Apple Log with Rec.709 monitoring LUT
            var exp = ExposureSettings()
            exp.isManualExposure = true
            exp.isShutterAngleLocked = true
            exp.shutterAngleDegrees = 180.0
            exp.shutterSpeed = ShutterSpeed.fromShutterAngle(180.0, fps: 24.0)
            exp.iso = 400

            var mon = MonitoringSettings()
            mon.colorProfile = .appleLog
            mon.activeLUTName = "Vulpes Film 709"
            mon.lutApplicationMode = .monitorOnly

            return ShootingPreset(
                id: .c3,
                name: "Cinema Log",
                captureMode: .video,
                photoFormatKind: .heif,
                photoResolution: .mp12,
                videoCodecPreset: .hevc10Bit,
                videoFrameRate: .fps24,
                exposure: exp,
                isoCeiling: nil,
                antiShakeShutter: true,
                shutterFloorSeconds: nil,
                selectedLens: .wide24,
                macroMode: .off,
                monitoring: mon
            )
        }
    }

    public static var factoryDefaults: [PresetBankID: ShootingPreset] {
        [
            .c1: factoryDefault(for: .c1),
            .c2: factoryDefault(for: .c2),
            .c3: factoryDefault(for: .c3)
        ]
    }
}

/// True Blackout / Astrophotography mode & Intervalometer configuration.
public struct AstroSettings: Equatable, Sendable, Codable {
    public var isBlackoutEnabled: Bool = false
    /// Extra software dimming veil (0.0 .. 0.85) stacked on top of 0.0 system brightness.
    public var extraDimmingOpacity: Double = 0.45
    /// Intervalometer delay between shots (seconds).
    public var intervalSeconds: Double = 5.0
    /// Total shots for sequence (0 = unlimited until stopped).
    public var totalShots: Int = 20

    public init() {}
}
