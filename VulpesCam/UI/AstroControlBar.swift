import SwiftUI

/// True Blackout / Astrophotography Control Bar (#FF2A2A on #000000 OLED pixels):
/// - 4x Infinity Focus Loupe trigger
/// - Long-exposure shutter presets (5s, 15s, 30s, BULB)
/// - Intervalometer (interval, shot count, start/stop, live countdown)
/// - Extra OLED software dimming slider
struct AstroControlBar: View {
    @ObservedObject var engine: CameraEngine
    var rotationAngle: Angle = .zero

    private let intervals: [Double] = [2, 5, 10, 30, 60]
    private let shotTargets: [Int] = [10, 20, 50, 0]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("ASTRO BLACKOUT")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                }
                .foregroundColor(.vulpesAstroRed)

                Spacer()

                // 4x Infinity Focus Loupe
                Button {
                    engine.engageInfinityFocusLoupe()
                } label: {
                    Text("4x ∞ LOUPE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(engine.isFocusLoupeActive ? Color.vulpesAstroRed : Color.black)
                        .foregroundColor(engine.isFocusLoupeActive ? .black : .vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed, lineWidth: 1))
                        .clipShape(Capsule())
                }

                // Exit Blackout
                Button {
                    engine.toggleAstroBlackout()
                } label: {
                    Text("EXIT")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.black)
                        .foregroundColor(.vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed.opacity(0.6), lineWidth: 1))
                        .clipShape(Capsule())
                }
            }

            // Long-Exposure Quick Presets (5s, 15s, 30s, BULB)
            HStack(spacing: 6) {
                Text("EXP")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAstroRed.opacity(0.8))

                ForEach([5.0, 15.0, 30.0], id: \.self) { secs in
                    let active = engine.exposure.isManualExposure && engine.exposure.shutterSpeed == .seconds(secs)
                    Button {
                        var updated = engine.exposure
                        updated.isManualExposure = true
                        updated.shutterSpeed = .seconds(secs)
                        engine.updateExposure(updated)
                        HapticsManager.shared.tick()
                    } label: {
                        Text("\(Int(secs))s")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(active ? Color.vulpesAstroRed : Color.black)
                            .foregroundColor(active ? .black : .vulpesAstroRed)
                            .overlay(Capsule().stroke(Color.vulpesAstroRed.opacity(0.6), lineWidth: 1))
                            .clipShape(Capsule())
                    }
                }

                let isBulb = engine.exposure.isManualExposure && engine.exposure.shutterSpeed.isBulb
                Button {
                    var updated = engine.exposure
                    updated.isManualExposure = true
                    updated.shutterSpeed = .bulb
                    engine.updateExposure(updated)
                    HapticsManager.shared.tick()
                } label: {
                    Text("BULB")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(isBulb ? Color.vulpesAstroRed : Color.black)
                        .foregroundColor(isBulb ? .black : .vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed.opacity(0.6), lineWidth: 1))
                        .clipShape(Capsule())
                }

                Spacer()
            }

            // Intervalometer Row
            HStack(spacing: 6) {
                Menu {
                    ForEach(intervals, id: \.self) { sec in
                        Button("\(Int(sec))s Interval") {
                            engine.astro.intervalSeconds = sec
                        }
                    }
                } label: {
                    Text("INT \(Int(engine.astro.intervalSeconds))s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black)
                        .foregroundColor(.vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed.opacity(0.6), lineWidth: 1))
                        .clipShape(Capsule())
                }

                Menu {
                    ForEach(shotTargets, id: \.self) { count in
                        Button(count == 0 ? "Unlimited (∞)" : "\(count) Shots") {
                            engine.astro.totalShots = count
                        }
                    }
                } label: {
                    Text(engine.astro.totalShots == 0 ? "∞ SHOTS" : "\(engine.astro.totalShots) SHOTS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black)
                        .foregroundColor(.vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed.opacity(0.6), lineWidth: 1))
                        .clipShape(Capsule())
                }

                Spacer()

                if engine.isIntervalometerRunning {
                    Text("\(engine.intervalometerShotCount)/\(engine.astro.totalShots == 0 ? "∞" : "\(engine.astro.totalShots)") · \(String(format: "%.1fs", engine.intervalometerCountdownSeconds))")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(.vulpesAstroRed)
                }

                Button {
                    if engine.isIntervalometerRunning {
                        engine.stopIntervalometer()
                    } else {
                        engine.startIntervalometer()
                    }
                } label: {
                    Text(engine.isIntervalometerRunning ? "STOP SEQ" : "START SEQ")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(engine.isIntervalometerRunning ? Color.vulpesAstroRed : Color.black)
                        .foregroundColor(engine.isIntervalometerRunning ? .black : .vulpesAstroRed)
                        .overlay(Capsule().stroke(Color.vulpesAstroRed, lineWidth: 1))
                        .clipShape(Capsule())
                }
            }

            // Ultra-Low Brightness Dimming Veil Slider
            HStack(spacing: 8) {
                Text("DIM")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAstroRed.opacity(0.8))
                Slider(value: $engine.astro.extraDimmingOpacity, in: 0.0...0.85)
                    .tint(.vulpesAstroRed)
                Text("\(Int(engine.astro.extraDimmingOpacity * 100))%")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.vulpesAstroRed)
                    .frame(width: 32, alignment: .trailing)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.92))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.vulpesAstroRed.opacity(0.5), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, VulpesMetrics.horizontalMargin)
    }
}
