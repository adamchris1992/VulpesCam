import Foundation

/// Cinema video frame rate options (23.98 to 240 fps).
public enum VideoFrameRate: Double, CaseIterable, Identifiable, Sendable, Codable {
    case fps23_98 = 23.976
    case fps24 = 24.0
    case fps25 = 25.0
    case fps29_97 = 29.97
    case fps30 = 30.0
    case fps48 = 48.0
    case fps50 = 50.0
    case fps60 = 60.0
    case fps120 = 120.0
    case fps240 = 240.0

    public var id: Double { rawValue }

    public var label: String {
        switch self {
        case .fps23_98: return "23.98"
        case .fps24: return "24"
        case .fps25: return "25"
        case .fps29_97: return "29.97"
        case .fps30: return "30"
        case .fps48: return "48"
        case .fps50: return "50"
        case .fps60: return "60"
        case .fps120: return "120"
        case .fps240: return "240"
        }
    }
}

/// Cinema timecode source modes.
public enum TimecodeMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case runRecord = "REC RUN"
    case timeOfDay = "TOD"
    case tentacleSync = "TENTACLE"

    public var id: String { rawValue }
}

/// Formats SMPTE timecode strings and storage remaining countdowns.
public enum CinemaTelemetryFormatter {
    public static func formatTimecode(seconds: Double, fps: Double) -> String {
        let clamped = max(seconds, 0)
        let totalSeconds = Int(clamped)
        let hours = (totalSeconds / 3600) % 24
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        let safeFPS = max(fps, 1.0)
        let fractional = clamped - Double(totalSeconds)
        let frames = min(Int(fractional * safeFPS), Int(safeFPS.rounded()) - 1)
        return String(format: "%02d:%02d:%02d:%02d", hours, minutes, secs, max(frames, 0))
    }

    public static func formatTimeOfDay(date: Date = Date(), fps: Double) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let h = comps.hour ?? 0
        let m = comps.minute ?? 0
        let s = comps.second ?? 0
        let ns = Double(comps.nanosecond ?? 0) / 1_000_000_000.0
        let safeFPS = max(fps, 1.0)
        let frames = min(Int(ns * safeFPS), Int(safeFPS.rounded()) - 1)
        return String(format: "%02d:%02d:%02d:%02d", h, m, s, max(frames, 0))
    }

    public static func formatStorageCountdown(availableBytes: Int64, bytesPerSecond: Double) -> String {
        guard availableBytes > 0, bytesPerSecond > 0 else { return "00:00:00" }
        let totalSeconds = Int(Double(availableBytes) / bytesPerSecond)
        let hours = min(totalSeconds / 3600, 99)
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, secs)
    }
}
