import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var engine: CameraEngine
    @State private var showManualPanel = false
    @State private var isPinching = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal Viewfinder with Pinch-to-Zoom
            MetalViewfinderView(renderer: engine.viewfinderRenderer)
                .ignoresSafeArea()
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            if !isPinching {
                                isPinching = true
                                engine.beginPinchZoom()
                            }
                            engine.updatePinchZoom(scale: value)
                        }
                        .onEnded { _ in
                            isPinching = false
                        }
                )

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

                // Collapsible Zoom & Macro Selector
                LensSelectorBar(
                    selectedLens: engine.selectedLens,
                    displayZoomFactor: engine.displayZoomFactor,
                    macroMode: engine.macroMode,
                    onSelectLens: { engine.selectLens($0) },
                    onSelectMacroMode: { engine.setMacroMode($0) }
                )

                // Bigger PHOTO / VIDEO Toggle
                CaptureFormatBar(
                    selectedMode: engine.captureFormat.mode,
                    onSelectMode: { engine.setCaptureMode($0) }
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
            Spacer()

            // Image / Video Format Menu
            Menu {
                Section("Photo Format") {
                    ForEach(CaptureFormat.photoFormats) { format in
                        Button {
                            engine.selectCaptureFormat(format)
                        } label: {
                            HStack {
                                Text(format.rawValue)
                                if engine.captureFormat == format {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(!isFormatAvailable(format))
                    }
                }

                Section("Video Format") {
                    ForEach(CaptureFormat.videoFormats) { format in
                        Button {
                            engine.selectCaptureFormat(format)
                        } label: {
                            HStack {
                                Text(format.rawValue)
                                if engine.captureFormat == format {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(!isFormatAvailable(format))
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 12, weight: .semibold))
                    Text(engine.captureFormat.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.65))
                .foregroundColor(.white)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
    }

    private var bottomControls: some View {
        HStack(spacing: 42) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showManualPanel.toggle()
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 22))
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

            // Open Apple Photo Gallery
            Button {
                openPhotoGallery()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 22))
                    Text("PHOTOS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundColor(.white)
                .frame(width: 60)
            }
        }
        .padding(.top, 4)
    }

    private func isFormatAvailable(_ format: CaptureFormat) -> Bool {
        switch format {
        case .heif, .jpeg, .video4KHEVC:
            return true
        case .proRAW12:
            return engine.supportsProRAW
        case .proRAW48:
            return engine.supportsProRAW && engine.supports48MP
        case .video4KProRes:
            return engine.supportsProRes
        }
    }

    private func openPhotoGallery() {
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url)
    }
}
