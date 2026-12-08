import Combine
import CoreMotion
import SwiftUI
import UIKit

/// Tracks physical device orientation via CoreMotion gravity/accelerometer
/// so HUD icons, level, and photo/video capture rotate upright even when
/// iOS Portrait Orientation Lock is enabled in Control Center.
@MainActor
final class DeviceOrientationObserver: ObservableObject {
    @Published private(set) var deviceOrientation: UIDeviceOrientation = .portrait

    private let motionManager = CMMotionManager()
    private var cancellable: AnyCancellable?

    init() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 1.0 / 15.0
            motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let acceleration = data?.acceleration else { return }
                let x = acceleration.x
                let y = acceleration.y
                let z = acceleration.z
                Task { @MainActor [weak self] in
                    self?.handleGravity(x: x, y: y, z: z)
                }
            }
        } else {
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
    }

    private func handleGravity(x: Double, y: Double, z: Double) {
        guard let newOrientation = Self.orientation(fromGravityX: x, y: y, z: z),
              newOrientation != deviceOrientation else {
            return
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            self.deviceOrientation = newOrientation
        }
    }

    /// Maps raw accelerometer gravity vector `(x, y, z)` to a `UIDeviceOrientation`,
    /// returning `nil` when the device is nearly flat or inside the hysteresis deadband
    /// so the previous orientation is preserved.
    nonisolated static func orientation(fromGravityX x: Double, y: Double, z: Double) -> UIDeviceOrientation? {
        guard abs(z) <= 0.78 else { return nil }
        let threshold = 0.55
        if abs(x) >= abs(y) {
            if x < -threshold { return .landscapeLeft }
            if x > threshold { return .landscapeRight }
        } else {
            if y < -threshold { return .portrait }
            if y > threshold { return .portraitUpsideDown }
        }
        return nil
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
        Self.videoRotationAngle(for: deviceOrientation, isFrontCamera: false)
    }

    func captureVideoRotationAngle(isFrontCamera: Bool) -> CGFloat {
        Self.videoRotationAngle(for: deviceOrientation, isFrontCamera: isFrontCamera)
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

    nonisolated static func videoRotationAngle(for orientation: UIDeviceOrientation, isFrontCamera: Bool = false) -> CGFloat {
        switch orientation {
        case .landscapeLeft:
            return isFrontCamera ? 180 : 0
        case .landscapeRight:
            return isFrontCamera ? 0 : 180
        case .portraitUpsideDown:
            return 270
        default:
            return 90
        }
    }
}
