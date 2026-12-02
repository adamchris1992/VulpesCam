import AppIntents
import Foundation
import LockedCameraCapture

/// Shared AppIntent bridging the Lock Screen / Control Center / Action Button ControlWidget
/// to `VulpesCamLockedExtension` on iOS 18+.
@available(iOS 18.0, *)
struct VulpesCaptureIntent: CameraCaptureIntent {
    struct CaptureContext: Codable, Sendable {
        var defaultLens: String = "1x"

        nonisolated init(defaultLens: String = "1x") {
            self.defaultLens = defaultLens
        }
    }

    typealias AppContext = CaptureContext

    static let title: LocalizedStringResource = "Open VulpesCam"
    static let description = IntentDescription("Launch VulpesCam directly from the Lock Screen, Control Center, or Action Button.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}
