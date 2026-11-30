import SwiftUI

struct ContentView: View {
    @ObservedObject var engine: CameraEngine
    @State private var showManualPanel = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal Viewfinder
            MetalViewfinderView(renderer: engine.viewfinderRenderer)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                // Top HUD
                topHUD

                if let status = engine.statusMessage {
                    Text(status)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Capsule())
                }

                if let error = engine.errorMessage {
                    Text(error)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.8))
                        .clipShape(Capsule())
                        .onTapGesture {
                            engine.errorMessage = nil
                        }
                }

                Spacer()

                if showManualPanel {
                    ManualControlsSheet(
                        exposure: $engine.exposure,
                        onApply: { updated in
                            engine.updateExposure(updated)
                        }
                    )
                }

                // Lens & Macro Lock Selector
                LensSelectorBar(
                    selectedLens: engine.selectedLens,
                    macroLockEnabled: engine.macroLockEnabled,
                    onSelectLens: { engine.selectLens($0) },
                    onToggleMacroLock: { engine.setMacroLock($0) }
                )

                // Format Selector
                CaptureFormatBar(
                    selectedFormat: engine.captureFormat,
                    supportsProRAW: engine.supportsProRAW,
                    supports48MP: engine.supports48MP,
                    supportsProRes: engine.supportsProRes,
                    onSelectFormat: { engine.selectCaptureFormat($0) }
                )

                // Bottom Action Bar
                bottomControls
            }
            .padding(.vertical, 12)
        }
        .preferredColorScheme(.dark)
    }

    private var topHUD: some View {
        HStack {
            // Cold-Start Latency Indicator
            HStack(spacing: 5) {
                Circle()
                    .fill(engine.isSessionRunning ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                if let ms = engine.coldStartDurationMs {
                    Text(String(format: "%.0fms", ms))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(ms < 300 ? .green : .yellow)
                } else {
                    Text("STARTING")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.6))
            .clipShape(Capsule())

            Spacer()

            // Direct Photos + Custom Album Mirror Toggle
            Button {
                engine.mirrorToCustomAlbum.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: engine.mirrorToCustomAlbum ? "rectangle.stack.badge.plus" : "photo")
                        .font(.system(size: 12))
                    Text(engine.mirrorToCustomAlbum ? "ALBUM: ON" : "ALBUM: OFF")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(engine.mirrorToCustomAlbum ? Color.orange.opacity(0.9) : Color.black.opacity(0.6))
                .foregroundColor(engine.mirrorToCustomAlbum ? .black : .white)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
    }

    private var bottomControls: some View {
        HStack(spacing: 36) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showManualPanel.toggle()
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 20))
                    Text("MANUAL")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundColor(showManualPanel ? .orange : .white)
                .frame(width: 60)
            }

            // Shutter / Record Button
            Button {
                engine.handleShutterTap()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 3)
                        .frame(width: 74, height: 74)

                    if engine.captureFormat.isVideo {
                        RoundedRectangle(cornerRadius: engine.isRecordingVideo ? 6 : 30)
                            .fill(Color.red)
                            .frame(width: engine.isRecordingVideo ? 28 : 58, height: engine.isRecordingVideo ? 28 : 58)
                    } else if engine.isBulbCapturing {
                        VStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.orange)
                                .frame(width: 24, height: 24)
                            Text(String(format: "%.1fs", engine.bulbElapsedSeconds))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(.orange)
                        }
                    } else {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 60, height: 60)
                    }
                }
            }

            // Active Exposure Summary
            VStack(alignment: .trailing, spacing: 2) {
                Text(engine.exposure.isManualExposure ? engine.exposure.shutterSpeed.displayString : "AUTO")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(engine.exposure.isManualExposure ? .orange : .white)
                Text(engine.exposure.isManualExposure ? "ISO \(Int(engine.exposure.iso))" : "AE")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
            }
            .frame(width: 60, alignment: .trailing)
        }
        .padding(.top, 4)
    }
}
