import SwiftUI

/// Interactive Viewfinder Overlay:
/// - Single-tap combined AF/AE reticle that splits into independent Focus ([ ]) and Exposure (☀) when dragged
/// - 2x/4x Picture-in-Picture Focus Loupe when scrubbing focus
struct ViewfinderOverlayView: View {
    @ObservedObject var engine: CameraEngine
    let isHUDHidden: Bool
    var rotationAngle: Angle = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Tap target for AF/AE reticle (double-tap removes reticle and returns to center AF/AE)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        engine.resetReticle()
                    }
                    .onTapGesture(count: 1) { location in
                        let norm = CGPoint(
                            x: location.x / max(geo.size.width, 1),
                            y: location.y / max(geo.size.height, 1)
                        )
                        engine.setCombinedFocusAndExposure(at: norm)
                    }

                // Combined or Split AF/AE Reticle
                if !isHUDHidden {
                    if engine.isSplitReticle {
                        if let fp = engine.focusPoint {
                            focusBracketReticle(size: geo.size, normalized: fp)
                        }
                        if let ep = engine.exposurePoint {
                            exposureSunReticle(size: geo.size, normalized: ep)
                        }
                    } else if let combined = engine.focusPoint {
                        combinedReticle(size: geo.size, normalized: combined)
                    }
                }

                // 2x / 4x Picture-in-Picture Focus Loupe
                if engine.isFocusLoupeActive, !isHUDHidden {
                    focusLoupeOverlay
                        .rotationEffect(rotationAngle)
                        .position(x: geo.size.width - 78, y: 120)
                }
            }
        }
    }

    private func combinedReticle(size: CGSize, normalized: CGPoint) -> some View {
        let pt = CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
        return ZStack {
            RoundedRectangle(cornerRadius: 4)
                .stroke(engine.isHalfPressLocked ? Color.vulpesAmber : Color.white, lineWidth: 1.5)
                .frame(width: 58, height: 58)
            Image(systemName: "sun.max.fill")
                .font(.system(size: 13))
                .foregroundColor(.vulpesAmber)
                .offset(x: 24, y: -24)
        }
        .position(pt)
        .gesture(
            DragGesture()
                .onChanged { value in
                    let newNorm = CGPoint(
                        x: value.location.x / max(size.width, 1),
                        y: value.location.y / max(size.height, 1)
                    )
                    // Dragging splits the reticle into independent Focus & Exposure points
                    engine.setSplitExposurePoint(newNorm)
                }
        )
    }

    private func focusBracketReticle(size: CGSize, normalized: CGPoint) -> some View {
        let pt = CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
        return ZStack {
            RoundedRectangle(cornerRadius: 3)
                .stroke(Color.vulpesAmber, lineWidth: 1.8)
                .frame(width: 52, height: 52)
            Text("[ AF ]")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(.vulpesAmber)
                .offset(y: -33)
        }
        .position(pt)
        .gesture(
            DragGesture()
                .onChanged { value in
                    let newNorm = CGPoint(
                        x: value.location.x / max(size.width, 1),
                        y: value.location.y / max(size.height, 1)
                    )
                    engine.setSplitFocusPoint(newNorm)
                }
        )
    }

    private func exposureSunReticle(size: CGSize, normalized: CGPoint) -> some View {
        let pt = CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
        return ZStack {
            Circle()
                .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(width: 44, height: 44)
            Image(systemName: "sun.max.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.yellow)
            Text("AE")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(.yellow)
                .offset(y: -29)
        }
        .position(pt)
        .gesture(
            DragGesture()
                .onChanged { value in
                    let newNorm = CGPoint(
                        x: value.location.x / max(size.width, 1),
                        y: value.location.y / max(size.height, 1)
                    )
                    engine.setSplitExposurePoint(newNorm)
                }
        )
    }

    private var focusLoupeOverlay: some View {
        VStack(spacing: 4) {
            ZStack {
                if let cgImage = engine.focusLoupeImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 112, height: 112)
                        .clipped()
                } else {
                    Color.vulpesBlack
                        .frame(width: 112, height: 112)
                        .overlay(
                            Text("FOCUS LOUPE")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(.vulpesAmber)
                        )
                }

                // Crosshair
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .light))
                    .foregroundColor(.vulpesAmber.opacity(0.85))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.vulpesAmber, lineWidth: 1.5)
            )

            Button {
                let nextZoom: CGFloat = engine.focusLoupeZoom < 3.0 ? 4.0 : 2.0
                engine.setFocusLoupe(active: true, zoom: nextZoom)
                HapticsManager.shared.detent()
            } label: {
                Text("\(Int(engine.focusLoupeZoom))x LOUPE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.vulpesBlack.opacity(0.85))
                    .foregroundColor(.vulpesAmber)
                    .clipShape(Capsule())
            }
        }
    }
}
