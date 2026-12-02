import AppIntents
import Foundation
import LockedCameraCapture

/// Standard AppIntent for Lock Screen / Control Center / Action Button launch.
/// Uses `openAppWhenRun = true` so it works cleanly with Wildcard provisioning profiles,
/// unlocking via Face ID and opening VulpesCam directly into the camera.
@available(iOS 18.0, *)
struct OpenVulpesCamIntent: AppIntent {
    static let title: LocalizedStringResource = "Open VulpesCam"
    static let description = IntentDescription("Launch VulpesCam directly from the Lock Screen, Control Center, or Action Button.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Retained CameraCaptureIntent for future Explicit App ID LockedCameraCapture support.
@available(iOS 18.0, *)
struct VulpesCaptureIntent: CameraCaptureIntent {
    struct CaptureContext: Codable, Sendable {
        var defaultLens: String = "1x"

        nonisolated init(defaultLens: String = "1x") {
            self.defaultLens = defaultLens
        }
    }

    typealias AppContext = CaptureContext

    static let title: LocalizedStringResource = "Open VulpesCam (Locked)"
    static let description = IntentDescription("Launch VulpesCam Locked Capture Extension.")

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}
