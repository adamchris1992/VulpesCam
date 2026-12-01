import SwiftUI

/// Top Status Bar for Photo Mode:
/// - Classic analog Hardware Exposure Meter (-3 .. 0 .. +3 EV)
/// - Format pills (P0 RAW | ProRAW | HEIF | RAW+HEIF) & Resolution pills (12MP | 24MP | 48MP)
/// - Flash toggle (AUTO / ON / OFF)
/// - Live RGB Histogram
struct PhotoTopStatusBar: View {
    @ObservedObject var engine: CameraEngine

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Hardware Exposure Meter (-3 .. 0 .. +3 EV)
                HardwareExposureMeterView(evOffset: engine.meteredExposureOffset)

                Spacer(minLength: 4)

                // Live RGB Histogram
                RGBHistogramView(data: engine.histogram)
                    .frame(width: 84, height: 30)

                // Flash Button (Auto / On / Off)
                Button {
                    engine.cycleFlashMode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: engine.flashMode.symbolName)
                            .font(.system(size: 11, weight: .bold))
                        Text(engine.flashMode.rawValue)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(engine.flashMode == .on ? Color.vulpesAmber : Color.vulpesHUD)
                    .foregroundColor(engine.flashMode == .on ? .black : .vulpesAmber)
                    .overlay(
                        Capsule().stroke(Color.vulpesBorder, lineWidth: 1)
                    )
                    .clipShape(Capsule())
                }
                .accessibilityLabel("Flash \(engine.flashMode.rawValue)")
            }

            // Format & Resolution Pills
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(PhotoFormatKind.allCases) { kind in
                            let selected = engine.photoFormatKind == kind
                            Button {
                                engine.selectPhotoFormat(kind)
                            } label: {
                                Text(kind.rawValue)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.vulpesAmber : Color.vulpesHUD)
                                    .foregroundColor(selected ? .black : .white)
                                    .overlay(
                                        Capsule().stroke(selected ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1)
                                    )
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }

                HStack(spacing: 4) {
                    ForEach(PhotoResolution.allCases) { res in
                        let selected = engine.photoResolution == res
                        let enabled = isResolutionAvailable(res)
                        Button {
                            engine.selectPhotoResolution(res)
                        } label: {
                            Text(res.label)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .background(selected ? Color.vulpesAmber : Color.vulpesHUD)
                                .foregroundColor(selected ? .black : (enabled ? .white : .gray))
                                .overlay(
                                    Capsule().stroke(selected ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1)
                                )
                                .clipShape(Capsule())
                        }
                        .disabled(!enabled)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func isResolutionAvailable(_ res: PhotoResolution) -> Bool {
        switch res {
        case .mp12: return true
        case .mp24: return engine.supports24MP || true
        case .mp48: return engine.supports48MP
        }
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
                        .font(.system(size: 8, weight: tick == 0 ? .heavy : .medium, design: .monospaced))
                        .foregroundColor(tick == 0 ? .vulpesAmber : .white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                }
            }

            GeometryReader { geo in
                let width = geo.size.width
                let clamped = CGFloat(min(max(evOffset, -3.0), 3.0))
                let normalized = (clamped + 3.0) / 6.0
                let needleX = normalized * width

                ZStack(alignment: .leading) {
                    // Scale baseline
                    Rectangle()
                        .fill(Color.white.opacity(0.25))
                        .frame(height: 1.5)

                    // Tick marks
                    HStack(spacing: 0) {
                        ForEach(0..<13, id: \.self) { idx in
                            Rectangle()
                                .fill(idx == 6 ? Color.vulpesAmber : Color.white.opacity(0.45))
                                .frame(width: idx % 2 == 0 ? 1.5 : 1, height: idx % 2 == 0 ? 7 : 4)
                            if idx < 12 {
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    // Live analog needle
                    TrianglePointer()
                        .fill(abs(evOffset) < 0.15 ? Color.vulpesAmber : Color.white)
                        .frame(width: 7, height: 6)
                        .offset(x: min(max(needleX - 3.5, 0), max(width - 7, 0)), y: 5)
                }
            }
            .frame(height: 12)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(width: 148)
        .background(Color.vulpesHUD)
        .overlay(
            RoundedRectangle(cornerRadius: 8).stroke(Color.vulpesBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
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

/// Live 32-bin RGB Histogram rendered on an OLED-black pill.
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
        .padding(4)
        .background(Color.vulpesHUD)
        .overlay(
            RoundedRectangle(cornerRadius: 7).stroke(Color.vulpesBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7))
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
