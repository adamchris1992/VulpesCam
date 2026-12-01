import AVFoundation
import Foundation

/// High-level capture mode (still photography vs. video recording).
public enum CaptureMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case photo = "PHOTO"
    case video = "VIDEO"

    public var id: String { rawValue }
}

/// Camera flash / torch mode.
public enum FlashMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case auto = "AUTO"
    case on = "ON"
    case off = "OFF"

    public var id: String { rawValue }

    public var avFlashMode: AVCaptureDevice.FlashMode {
        switch self {
        case .auto: return .auto
        case .on: return .on
        case .off: return .off
        }
    }

    public var symbolName: String {
        switch self {
        case .auto: return "bolt.badge.a.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
    }

    public func next() -> FlashMode {
        switch self {
        case .auto: return .on
        case .on: return .off
        case .off: return .auto
        }
    }
}

/// Stage 2 Photo Format pills (P0 Bayer RAW, Apple ProRAW, HEIF, RAW+HEIF).
public enum PhotoFormatKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case p0RAW = "P0 RAW"
    case proRAW = "ProRAW"
    case heif = "HEIF"
    case rawPlusHEIF = "RAW+HEIF"

    public var id: String { rawValue }

    public var includesRAW: Bool {
        self == .p0RAW || self == .proRAW || self == .rawPlusHEIF
    }

    public var isProRAW: Bool {
        self == .proRAW
    }

    public var includesProcessedHEIF: Bool {
        self == .heif || self == .rawPlusHEIF || self == .proRAW
    }
}

/// Stage 2 Photo Resolution pills (12MP | 24MP | 48MP).
public enum PhotoResolution: Int, CaseIterable, Identifiable, Sendable, Codable {
    case mp12 = 12
    case mp24 = 24
    case mp48 = 48

    public var id: Int { rawValue }

    public var label: String { "\(rawValue)MP" }

    public var targetPixelCount: Int64 {
        switch self {
        case .mp12: return 12_000_000
        case .mp24: return 24_000_000
        case .mp48: return 48_000_000
        }
    }
}

/// Stage 2 Cinema Video Codec / Resolution presets.
public enum VideoCodecPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case hevc10Bit = "HEVC 10-bit"
    case proRes422HQ = "4K ProRes 422 HQ"
    case proResRAW = "ProRes RAW"
    case openGate43 = "Open Gate 4:3"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .hevc10Bit: return "HEVC 10b"
        case .proRes422HQ: return "ProRes HQ"
        case .proResRAW: return "ProRes RAW"
        case .openGate43: return "4:3 GATE"
        }
    }

    public var avCodec: AVVideoCodecType {
        switch self {
        case .hevc10Bit, .openGate43:
            return .hevc
        case .proRes422HQ, .proResRAW:
            return .proRes422HQ
        }
    }

    /// Estimated megabytes per second at 30fps, scaled linearly by FPS for storage countdown.
    public func estimatedBytesPerSecond(fps: Double) -> Double {
        let base30Mbps: Double
        switch self {
        case .hevc10Bit: base30Mbps = 100.0
        case .openGate43: base30Mbps = 130.0
        case .proRes422HQ: base30Mbps = 754.0
        case .proResRAW: base30Mbps = 1150.0
        }
        let scale = max(fps, 1.0) / 30.0
        return (base30Mbps * scale * 1_000_000.0) / 8.0
    }
}

/// Baseline Stage 1 photo and video capture formats (kept for compatibility and engine mapping).
public enum CaptureFormat: String, CaseIterable, Identifiable, Sendable, Codable {
    case heif = "HEIF"
    case jpeg = "JPEG"
    case proRAW12 = "ProRAW 12MP"
    case proRAW48 = "ProRAW 48MP"
    case video4KHEVC = "4K HEVC"
    case video4KProRes = "4K ProRes"

    public var id: String { rawValue }

    public var mode: CaptureMode {
        switch self {
        case .heif, .jpeg, .proRAW12, .proRAW48:
            return .photo
        case .video4KHEVC, .video4KProRes:
            return .video
        }
    }

    public var isPhoto: Bool { mode == .photo }
    public var isVideo: Bool { mode == .video }
    public var isProRAW: Bool { self == .proRAW12 || self == .proRAW48 }

    public var targetPhotoMegapixels: Int? {
        switch self {
        case .proRAW12: return 12
        case .proRAW48: return 48
        default: return nil
        }
    }

    public var videoCodec: AVVideoCodecType? {
        switch self {
        case .video4KHEVC: return .hevc
        case .video4KProRes: return .proRes422
        default: return nil
        }
    }

    public static var photoFormats: [CaptureFormat] {
        [.heif, .jpeg, .proRAW12, .proRAW48]
    }

    public static var videoFormats: [CaptureFormat] {
        [.video4KHEVC, .video4KProRes]
    }
}
