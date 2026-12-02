import SwiftUI

/// Streamlined single-row Top HUD for Photo Mode:
/// - Left: Compact Format & Resolution pill (e.g. "HEIF · 24MP") opening a clean menu
/// - Right: Compact EV pill (expands Hardware Exposure Meter + RGB Histogram on tap) & Flash pill
struct PhotoTopStatusBar: View {
    @ObservedObject var engine: CameraEngine
    var rotationAngle: Angle = .zero
    var onOpenMonitoring: (() -> Void)? = nil
    @State private var showMeterPopover = false

    private var isLandscape: Bool { abs(rotationAngle.degrees) == 90 }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Left Group: Compact Format · Resolution Selector Pill (Simplified on Front Camera)
                if engine.isFrontCamera {
                    Text("HEIF")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: VulpesMetrics.pillHeight)
                        .background(Color.vulpesHUD)
                        .foregroundColor(.white)
                        .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
                        .clipShape(Capsule())
                        .rotationEffect(rotationAngle)
                        .frame(minHeight: VulpesMetrics.minHitTarget)
                        .accessibilityLabel("Front Camera HEIF Format")
                } else {
                    Menu {
                        Section("Format") {
                            ForEach(PhotoFormatKind.allCases) { kind in
                                Button {
                                    engine.selectPhotoFormat(kind)
                                } label: {
                                    HStack {
                                        Text(kind.rawValue)
                                        if engine.photoFormatKind == kind {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }

                        Section("Resolution") {
                            ForEach(PhotoResolution.allCases) { res in
                                Button {
                                    engine.selectPhotoResolution(res)
                                } label: {
                                    HStack {
                                        Text(res.label)
                                        if engine.photoResolution == res {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                                .disabled(
                                (res == .mp48 && !engine.supports48MP) ||
                                (res == .mp24 && engine.photoFormatKind == .p0RAW)
                            )
                            }
                        }
                    } label: {
                        Group {
                            if isLandscape {
                                VStack(spacing: 1) {
                                    Text(engine.photoFormatKind.rawValue)
                                        .font(.system(size: 9, weight: .bold))
                                    Text(engine.photoResolution.label)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(.vulpesAmber)
                                }
                                .frame(width: 52, height: 38)
                            } else {
                                HStack(spacing: 5) {
                                    Text("\(engine.photoFormatKind.rawValue) · \(engine.photoResolution.label)")
                                        .font(.system(size: 11, weight: .semibold, design: .default))
                                        .monospacedDigit()
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(.vulpesMuted)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: VulpesMetrics.pillHeight)
                            }
                        }
                        .background(Color.vulpesHUD)
                        .foregroundColor(.white)
                        .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
                        .clipShape(Capsule())
                        .rotationEffect(rotationAngle)
                        .frame(minHeight: VulpesMetrics.minHitTarget)
                    }
                    .accessibilityLabel("Format and Resolution")
                }

                Spacer(minLength: 4)

                // Stage 4 Custom Shooting Banks (C1 / C2 / C3) & Astro Blackout
                PresetBankMenu(engine: engine, rotationAngle: rotationAngle)

                // Stage 3 Monitoring & Color Lab Pill
                if let onOpenMonitoring {
                    let assistActive = engine.monitoring.focusPeakingEnabled ||
                        engine.monitoring.falseColorEnabled ||
                        engine.monitoring.zebrasEnabled ||
                        engine.monitoring.activeLUTName != nil ||
                        engine.monitoring.horizonLevelEnabled
                    Button {
                        onOpenMonitoring()
                    } label: {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: VulpesMetrics.pillHeight, height: VulpesMetrics.pillHeight)
                            .background(assistActive ? Color.vulpesAmber : Color.vulpesHUD)
                            .foregroundColor(assistActive ? .black : .white)
                            .overlay(Circle().stroke(assistActive ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                            .clipShape(Circle())
                            .rotationEffect(rotationAngle)
                            .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                    }
                    .accessibilityLabel("Monitoring and Color Lab")
                }

                // Center/Right: Compact EV Pill (expands Hardware Meter + RGB Histogram on tap)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showMeterPopover.toggle()
                    }
                    HapticsManager.shared.tick()
                } label: {
                    let evActive = abs(engine.exposure.evBias) > 0.05
                    HStack(spacing: 4) {
                        Text("EV")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(evActive || showMeterPopover ? .black.opacity(0.75) : .vulpesMuted)
                        Text(String(format: "%+.1f", engine.exposure.evBias))
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: VulpesMetrics.pillHeight)
                    .background(evActive || showMeterPopover ? Color.vulpesAmber : Color.vulpesHUD)
                    .foregroundColor(evActive || showMeterPopover ? .black : .white)
                    .overlay(Capsule().stroke(evActive || showMeterPopover ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                    .clipShape(Capsule())
                    .rotationEffect(rotationAngle)
                    .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }
                .accessibilityLabel("Exposure Meter and Histogram")

                // Right: Flash Pill (AUTO / ON / OFF)
                Button {
                    engine.cycleFlashMode()
                } label: {
                    let isOn = engine.flashMode == .on
                    HStack(spacing: 4) {
                        Image(systemName: engine.flashMode.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                        Text(engine.flashMode.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: VulpesMetrics.pillHeight)
                    .background(isOn ? Color.vulpesAmber : Color.vulpesHUD)
                    .foregroundColor(isOn ? .black : .white)
                    .overlay(Capsule().stroke(isOn ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                    .clipShape(Capsule())
                    .rotationEffect(rotationAngle)
                    .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }
                .accessibilityLabel("Flash \(engine.flashMode.rawValue)")
            }
            .padding(.top, isLandscape ? 14 : 0)

            // Contextual Hardware Exposure Meter + Labeled RGB Histogram Drawer (Progressive Disclosure)
            if showMeterPopover {
                HStack(spacing: 10) {
                    HardwareExposureMeterView(evOffset: engine.meteredExposureOffset)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("RGB HISTOGRAM")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.vulpesMuted)
                        RGBHistogramView(data: engine.histogram)
                            .frame(height: 24)
                    }
                    .frame(width: 96)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.vulpesHUD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.vulpesBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, VulpesMetrics.horizontalMargin)
    }
}

/// Classic analog-style exposure meter (-3 .. 0 .. +3 EV) driven by `AVCaptureDevice.exposureTargetOffset`.
struct HardwareExposureMeterView: View {
    let evOffset: Float

    private let ticks: [Int] = [-3, -2, -1, 0, 1, 2, 3]

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(ticks, id: \.self) { tick in
                    Text(tick > 0 ? "+\(tick)" : "\(tick)")
                        .font(.system(size: 8, weight: tick == 0 ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundColor(tick == 0 ? .vulpesAmber : .vulpesMuted)
                        .frame(maxWidth: .infinity)
                }
            }

            GeometryReader { geo in
                let width = geo.size.width
                let clamped = CGFloat(min(max(evOffset, -3.0), 3.0))
                let normalized = (clamped + 3.0) / 6.0
                let needleX = normalized * width

                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 1.5)

                    HStack(spacing: 0) {
                        ForEach(0..<13, id: \.self) { idx in
                            Rectangle()
                                .fill(idx == 6 ? Color.vulpesAmber : Color.white.opacity(0.4))
                                .frame(width: idx % 2 == 0 ? 1.5 : 1, height: idx % 2 == 0 ? 7 : 4)
                            if idx < 12 {
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    TrianglePointer()
                        .fill(abs(evOffset) < 0.15 ? Color.vulpesAmber : Color.white)
                        .frame(width: 7, height: 6)
                        .offset(x: min(max(needleX - 3.5, 0), max(width - 7, 0)), y: 5)
                }
            }
            .frame(height: 12)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TrianglePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Live 32-bin RGB Histogram.
struct RGBHistogramView: View {
    let data: RGBHistogramData

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            drawChannel(data.red, color: .red.opacity(0.65), in: context, width: w, height: h)
            drawChannel(data.green, color: .green.opacity(0.6), in: context, width: w, height: h)
            drawChannel(data.blue, color: .blue.opacity(0.65), in: context, width: w, height: h)
        }
        .padding(3)
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func drawChannel(
        _ bins: [Float],
        color: Color,
        in context: GraphicsContext,
        width: CGFloat,
        height: CGFloat
    ) {
        guard bins.count > 1 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: height))
        let stepX = width / CGFloat(bins.count - 1)
        for (idx, val) in bins.enumerated() {
            let x = CGFloat(idx) * stepX
            let y = height - CGFloat(min(max(val, 0), 1)) * (height - 2)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: width, y: height))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }
}
