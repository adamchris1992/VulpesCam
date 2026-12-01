import SwiftUI

/// Renders non-interactive GPU/SwiftUI composition guides, cinema aspect ratio mattes,
/// and the dual-axis CoreMotion digital horizon level (turns green when dead level).
struct CompositionGuidesView: View {
    let guide: CompositionGuide
    let aspectMatte: AspectRatioMatte
    let horizonEnabled: Bool
    @ObservedObject var motionLevel: MotionLevelService
    let isLandscape: Bool

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // 1. Cinema Aspect Ratio Matte
                if let targetRatio = aspectMatte.ratio {
                    aspectMatteOverlay(in: size, targetRatio: effectiveRatio(targetRatio))
                }

                // 2. Composition Guides
                switch guide {
                case .none:
                    EmptyView()
                case .ruleOfThirds:
                    gridLines(in: size, ratios: [1.0 / 3.0, 2.0 / 3.0])
                case .goldenRatio:
                    gridLines(in: size, ratios: [0.382, 0.618])
                case .crosshair:
                    crosshairOverlay(in: size)
                }

                // 3. Dual-Axis Digital Horizon Level
                if horizonEnabled {
                    horizonLevelOverlay(in: size)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func effectiveRatio(_ landscapeRatio: CGFloat) -> CGFloat {
        // When held in portrait, invert landscape cinema ratios (except 9:16 which is already vertical)
        if !isLandscape && landscapeRatio > 1.0 {
            return 1.0 / landscapeRatio
        }
        return landscapeRatio
    }

    @ViewBuilder
    private func aspectMatteOverlay(in size: CGSize, targetRatio: CGFloat) -> some View {
        let currentRatio = size.width / max(size.height, 1)
        if currentRatio > targetRatio {
            // Pillarbox
            let activeW = size.height * targetRatio
            let barW = max((size.width - activeW) * 0.5, 0)
            HStack(spacing: 0) {
                Color.black.opacity(0.72).frame(width: barW)
                Spacer()
                Color.black.opacity(0.72).frame(width: barW)
            }
        } else {
            // Letterbox
            let activeH = size.width / max(targetRatio, 0.01)
            let barH = max((size.height - activeH) * 0.5, 0)
            VStack(spacing: 0) {
                Color.black.opacity(0.72).frame(height: barH)
                Spacer()
                Color.black.opacity(0.72).frame(height: barH)
            }
        }
    }

    private func gridLines(in size: CGSize, ratios: [CGFloat]) -> some View {
        Canvas { context, canvasSize in
            for r in ratios {
                let x = canvasSize.width * r
                var vPath = Path()
                vPath.move(to: CGPoint(x: x, y: 0))
                vPath.addLine(to: CGPoint(x: x, y: canvasSize.height))
                context.stroke(vPath, with: .color(.white.opacity(0.32)), lineWidth: 0.75)

                let y = canvasSize.height * r
                var hPath = Path()
                hPath.move(to: CGPoint(x: 0, y: y))
                hPath.addLine(to: CGPoint(x: canvasSize.width, y: y))
                context.stroke(hPath, with: .color(.white.opacity(0.32)), lineWidth: 0.75)
            }
        }
    }

    private func crosshairOverlay(in size: CGSize) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.45))
                .frame(width: 24, height: 1)
            Rectangle()
                .fill(Color.white.opacity(0.45))
                .frame(width: 1, height: 24)
        }
        .position(x: size.width * 0.5, y: size.height * 0.5)
    }

    private func horizonLevelOverlay(in size: CGSize) -> some View {
        let color: Color = motionLevel.isDeadLevel ? .green : .vulpesAmber
        let nearestCardinal = (motionLevel.rollDegrees / 90.0).rounded() * 90.0
        let rollDelta = motionLevel.rollDegrees - nearestCardinal
        let pitchOffset = CGFloat(min(max(motionLevel.pitchDegrees, -25), 25)) * 1.4

        return ZStack {
            // Fixed center reference ticks
            HStack(spacing: 56) {
                Rectangle().fill(color.opacity(0.55)).frame(width: 14, height: 1.5)
                Rectangle().fill(color.opacity(0.55)).frame(width: 14, height: 1.5)
            }

            // Moving roll + pitch bar
            Capsule()
                .fill(color)
                .frame(width: 52, height: 2.5)
                .offset(y: pitchOffset)
                .rotationEffect(.degrees(rollDelta))

            // Pitch center dot
            Circle()
                .stroke(color, lineWidth: 1.2)
                .frame(width: 8, height: 8)
        }
        .position(x: size.width * 0.5, y: size.height * 0.5)
    }
}
