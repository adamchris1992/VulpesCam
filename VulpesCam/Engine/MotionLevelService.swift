import Combine
import CoreMotion
import Foundation

/// CoreMotion-driven dual-axis digital horizon level (roll & pitch).
/// Turns green when dead level within ±1.0°.
@MainActor
final class MotionLevelService: ObservableObject {
    @Published private(set) var rollDegrees: Double = 0.0
    @Published private(set) var pitchDegrees: Double = 0.0
    @Published private(set) var isDeadLevel: Bool = false

    private let motionManager = CMMotionManager()
    private var isRunning = false

    func setEnabled(_ enabled: Bool) {
        if enabled && !isRunning {
            start()
        } else if !enabled && isRunning {
            stop()
        }
    }

    private func start() {
        guard motionManager.isDeviceMotionAvailable else { return }
        isRunning = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let g = motion.gravity
            // Roll relative to vertical portrait orientation; pitch forward/backward tilt
            let roll = atan2(g.x, -g.y) * 180.0 / .pi
            let pitch = atan2(g.z, sqrt(g.x * g.x + g.y * g.y)) * 180.0 / .pi

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.rollDegrees = roll
                self.pitchDegrees = pitch
                let nearestCardinal = (roll / 90.0).rounded() * 90.0
                self.isDeadLevel = abs(roll - nearestCardinal) <= 1.0 && abs(pitch) <= 2.0
            }
        }
    }

    private func stop() {
        motionManager.stopDeviceMotionUpdates()
        isRunning = false
    }
}
