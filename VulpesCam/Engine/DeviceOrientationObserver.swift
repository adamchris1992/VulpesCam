import Combine
import SwiftUI
import UIKit

/// Tracks physical device orientation (ignoring faceUp/faceDown/unknown)
/// so HUD icons and labels spin upright in place while the UI layout stays locked to portrait.
@MainActor
final class DeviceOrientationObserver: ObservableObject {
    @Published private(set) var deviceOrientation: UIDeviceOrientation = .portrait

    private var cancellable: AnyCancellable?

    init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        let current = UIDevice.current.orientation
        if Self.isValidInterfaceOrientation(current) {
            self.deviceOrientation = current
        }

        cancellable = NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
            .compactMap { _ in UIDevice.current.orientation }
            .filter { Self.isValidInterfaceOrientation($0) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newOrientation in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    self?.deviceOrientation = newOrientation
                }
            }
    }

    deinit {
        cancellable?.cancel()
    }

    /// Angle to rotate UI icons/labels so they appear upright relative to gravity.
    var uiRotationAngle: Angle {
        Self.rotationAngle(for: deviceOrientation)
    }

    var isLandscape: Bool {
        deviceOrientation == .landscapeLeft || deviceOrientation == .landscapeRight
    }

    /// Corresponding `AVCaptureConnection.videoRotationAngle` for upright photo/video capture.
    var captureVideoRotationAngle: CGFloat {
        Self.videoRotationAngle(for: deviceOrientation)
    }

    static func isValidInterfaceOrientation(_ orientation: UIDeviceOrientation) -> Bool {
        switch orientation {
        case .portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight:
            return true
        default:
            return false
        }
    }

    static func rotationAngle(for orientation: UIDeviceOrientation) -> Angle {
        switch orientation {
        case .landscapeLeft:
            return .degrees(90)
        case .landscapeRight:
            return .degrees(-90)
        case .portraitUpsideDown:
            return .degrees(180)
        default:
            return .degrees(0)
        }
    }

    static func videoRotationAngle(for orientation: UIDeviceOrientation) -> CGFloat {
        switch orientation {
        case .landscapeLeft:
            return 0
        case .landscapeRight:
            return 180
        case .portraitUpsideDown:
            return 270
        default:
            return 90
        }
    }
}
