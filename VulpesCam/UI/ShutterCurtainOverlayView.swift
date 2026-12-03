import SwiftUI
import UIKit

/// Visual timing and border styling constants for the zero-latency mechanical leaf-shutter blink.
enum LeafShutterSpec {
    static let fadeInDuration: TimeInterval = 0.025
    static let holdDuration: TimeInterval = 0.035
    static let fadeOutDuration: TimeInterval = 0.040
    static let totalDuration: TimeInterval = fadeInDuration + holdDuration + fadeOutDuration

    static let keyTimes: [NSNumber] = [
        0.0,
        NSNumber(value: fadeInDuration / totalDuration),
        NSNumber(value: (fadeInDuration + holdDuration) / totalDuration),
        1.0
    ]

    static func borderWidth(isAstroMode: Bool) -> CGFloat {
        isAstroMode ? 1.0 : 2.0
    }

    static func maxBorderOpacity(isAstroMode: Bool) -> Float {
        isAstroMode ? 0.45 : 0.9
    }
}

/// Non-blocking viewfinder curtain blink overlay clipped to the active viewfinder aspect ratio.
/// Renders a 100ms OLED-black (#000000) shutter blink with a 2pt #FFB800 inner border pulse
/// (or a dim 1pt #FF2A2A pulse at max opacity 0.45 in True Blackout / Astro Mode).
struct ShutterCurtainOverlayView: View {
    let trigger: UInt64
    let isAstroMode: Bool
    let aspectMatte: AspectRatioMatte
    let isLandscape: Bool

    var body: some View {
        GeometryReader { geo in
            let rect = activeViewfinderRect(in: geo.size)
            LeafShutterLayerView(trigger: trigger, isAstroMode: isAstroMode)
                .frame(width: rect.width, height: rect.height)
                .clipped()
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
    }

    private func activeViewfinderRect(in size: CGSize) -> CGRect {
        guard let targetRatio = aspectMatte.ratio else {
            return CGRect(origin: .zero, size: size)
        }
        let effectiveRatio = (!isLandscape && targetRatio > 1.0) ? (1.0 / targetRatio) : targetRatio
        let currentRatio = size.width / max(size.height, 1)
        if currentRatio > effectiveRatio {
            let activeW = size.height * effectiveRatio
            return CGRect(
                x: (size.width - activeW) * 0.5,
                y: 0,
                width: activeW,
                height: size.height
            )
        } else {
            let activeH = size.width / max(effectiveRatio, 0.001)
            return CGRect(
                x: 0,
                y: (size.height - activeH) * 0.5,
                width: size.width,
                height: activeH
            )
        }
    }
}

private struct LeafShutterLayerView: UIViewRepresentable {
    let trigger: UInt64
    let isAstroMode: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(lastTrigger: trigger)
    }

    func makeUIView(context: Context) -> LeafShutterContainerView {
        LeafShutterContainerView()
    }

    func updateUIView(_ uiView: LeafShutterContainerView, context: Context) {
        guard trigger != context.coordinator.lastTrigger else { return }
        context.coordinator.lastTrigger = trigger
        uiView.triggerBlink(isAstroMode: isAstroMode)
    }

    final class Coordinator {
        var lastTrigger: UInt64

        init(lastTrigger: UInt64) {
            self.lastTrigger = lastTrigger
        }
    }
}

private final class LeafShutterContainerView: UIView {
    private let curtainLayer = CALayer()
    private let borderLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true

        curtainLayer.backgroundColor = UIColor.black.cgColor
        curtainLayer.opacity = 0
        layer.addSublayer(curtainLayer)

        borderLayer.backgroundColor = UIColor.clear.cgColor
        borderLayer.opacity = 0
        layer.addSublayer(borderLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        curtainLayer.frame = bounds
        borderLayer.frame = bounds
        CATransaction.commit()
    }

    func triggerBlink(isAstroMode: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        curtainLayer.removeAllAnimations()
        borderLayer.removeAllAnimations()
        curtainLayer.opacity = 0
        borderLayer.opacity = 0
        borderLayer.borderWidth = LeafShutterSpec.borderWidth(isAstroMode: isAstroMode)
        borderLayer.borderColor = (
            isAstroMode
                ? UIColor(red: 1.0, green: 42.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0)
                : UIColor(red: 1.0, green: 0.7216, blue: 0.0, alpha: 1.0)
        ).cgColor
        CATransaction.commit()

        let timings = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeOut)
        ]

        let curtainAnim = CAKeyframeAnimation(keyPath: "opacity")
        curtainAnim.duration = LeafShutterSpec.totalDuration
        curtainAnim.values = [0.0, 1.0, 1.0, 0.0]
        curtainAnim.keyTimes = LeafShutterSpec.keyTimes
        curtainAnim.timingFunctions = timings
        curtainAnim.isRemovedOnCompletion = true
        curtainAnim.fillMode = .removed

        let maxBorder = LeafShutterSpec.maxBorderOpacity(isAstroMode: isAstroMode)
        let borderAnim = CAKeyframeAnimation(keyPath: "opacity")
        borderAnim.duration = LeafShutterSpec.totalDuration
        borderAnim.values = [0.0, maxBorder, maxBorder, 0.0]
        borderAnim.keyTimes = LeafShutterSpec.keyTimes
        borderAnim.timingFunctions = timings
        borderAnim.isRemovedOnCompletion = true
        borderAnim.fillMode = .removed

        curtainLayer.add(curtainAnim, forKey: "leafShutterCurtain")
        borderLayer.add(borderAnim, forKey: "leafShutterBorder")
    }
}
