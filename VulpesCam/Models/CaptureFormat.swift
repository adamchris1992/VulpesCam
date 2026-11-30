import AVFoundation
import Foundation

/// High-level capture mode (still photography vs. video recording).
public enum CaptureMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case photo = "PHOTO"
    case video = "VIDEO"

    public var id: String { rawValue }
}

/// Baseline Stage 1 photo and video capture formats.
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
