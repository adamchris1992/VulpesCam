import Foundation

/// Indefinitely retained user preferences (format, LUT, monitoring, flash, macro, banks)
/// vs. ephemeral session state (exposure & zoom) that resets after background inactivity.
struct RetainedCameraPreferences: Codable, Equatable, Sendable {
    var captureMode: CaptureMode = .photo
    var photoFormatKind: PhotoFormatKind = .heif
    var photoResolution: PhotoResolution = .mp12
    var videoCodecPreset: VideoCodecPreset = .hevc10Bit
    var videoFrameRate: VideoFrameRate = .fps24
    var flashMode: FlashMode = .auto
    var macroMode: MacroMode = .auto
    var monitoring: MonitoringSettings = MonitoringSettings()
    var presetBanks: [String: ShootingPreset] = [:]
}

final class SessionPersistence: @unchecked Sendable {
    static let defaultInactivityThreshold: TimeInterval = 300 // 5 minutes

    private let defaults: UserDefaults
    private let retainedKey = "com.vulpescam.retainedPreferences.v1"
    private let lastBackgroundKey = "com.vulpescam.lastBackgroundTimestamp.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadRetainedPreferences() -> RetainedCameraPreferences {
        guard let data = defaults.data(forKey: retainedKey),
              let decoded = try? JSONDecoder().decode(RetainedCameraPreferences.self, from: data) else {
            return RetainedCameraPreferences()
        }
        return decoded
    }

    func saveRetainedPreferences(_ prefs: RetainedCameraPreferences) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: retainedKey)
    }

    func recordBackgroundTimestamp(_ date: Date = Date()) {
        defaults.set(date.timeIntervalSince1970, forKey: lastBackgroundKey)
    }

    func lastBackgroundTimestamp() -> Date? {
        let ts = defaults.double(forKey: lastBackgroundKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    func shouldResetEphemeralState(
        now: Date = Date(),
        threshold: TimeInterval = defaultInactivityThreshold
    ) -> Bool {
        guard let last = lastBackgroundTimestamp() else { return false }
        return now.timeIntervalSince(last) >= threshold
    }
}
