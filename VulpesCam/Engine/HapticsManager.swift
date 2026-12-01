import CoreHaptics
import Foundation
import UIKit

/// Tactile Core Haptics feedback controller with automatic UIKit fallback
/// on devices/simulators that do not support Core Haptics.
@MainActor
final class HapticsManager {
    static let shared = HapticsManager()

    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)

    private init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        if supportsHaptics {
            prepareEngine()
        }
    }

    private func prepareEngine() {
        do {
            let hapticEngine = try CHHapticEngine()
            hapticEngine.playsHapticsOnly = true
            hapticEngine.isAutoShutdownEnabled = true
            hapticEngine.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            try hapticEngine.start()
            self.engine = hapticEngine
        } catch {
            self.engine = nil
        }
    }

    /// Subtle transient tick for thumb-wheel detents, EV swipes, and focus dial scrubbing.
    func tick() {
        if supportsHaptics, playTransient(intensity: 0.45, sharpness: 0.85) {
            return
        }
        selectionGenerator.selectionChanged()
    }

    /// Crisp detent for snapping to 0 EV, 180° shutter lock, native ISO*, or mode toggle.
    func detent() {
        if supportsHaptics, playTransient(intensity: 0.72, sharpness: 0.92) {
            return
        }
        lightImpact.impactOccurred(intensity: 0.8)
    }

    /// Stage 1 of the two-stage shutter button: AF/AE lock confirmation.
    func shutterHalfPress() {
        if supportsHaptics, playTransient(intensity: 0.55, sharpness: 0.6) {
            return
        }
        mediumImpact.impactOccurred(intensity: 0.65)
    }

    /// Stage 2 of the two-stage shutter button: mechanical shutter release.
    func shutterRelease() {
        if supportsHaptics, playTransient(intensity: 1.0, sharpness: 0.95) {
            return
        }
        heavyImpact.impactOccurred(intensity: 1.0)
    }

    func recordToggle() {
        if supportsHaptics, playTransient(intensity: 0.85, sharpness: 0.75) {
            return
        }
        mediumImpact.impactOccurred(intensity: 0.9)
    }

    private func playTransient(intensity: Float, sharpness: Float) -> Bool {
        guard let engine else { return false }
        do {
            try engine.start()
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ],
                relativeTime: 0
            )
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }
}
