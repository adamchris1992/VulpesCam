import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var engine: CameraEngine
    @ObservedObject private var orientationObserver: DeviceOrientationObserver

    init(engine: CameraEngine) {
        self.engine = engine
        self._orientationObserver = ObservedObject(wrappedValue: engine.orientationObserver)
    }
    @State private var isPinching = false
    @State private var isVideoHUDHidden = false
    @State private var showMonitoringLab = false
    @State private var showLatestCapture = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.vulpesBlack.ignoresSafeArea()

            // Hardware Shutter (Volume / Camera Control)
            HardwareShutterView {
                engine.handleShutterTap()
            }
            .frame(width: 0, height: 0)

            // Live Metal Viewfinder with Pinch-to-Zoom + Vertical Swipe Gestures
            MetalViewfinderView(renderer: engine.viewfinderRenderer)
                .ignoresSafeArea()

            // Zero-latency Mechanical Leaf-Shutter Curtain Blink
            ShutterCurtainOverlayView(
                trigger: engine.shutterBlinkTrigger,
                aspectMatte: engine.monitoring.aspectMatte,
                isLandscape: orientationObserver.isLandscape
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // Stage 3 Composition Guides, Aspect Mattes & Dual-Axis Horizon Level
            CompositionGuidesView(
                guide: engine.monitoring.compositionGuide,
                aspectMatte: engine.monitoring.aspectMatte,
                horizonEnabled: engine.monitoring.horizonLevelEnabled,
                motionLevel: engine.motionLevel,
                isLandscape: orientationObserver.isLandscape
            )
            .ignoresSafeArea()

            // Tap-to-focus / Split AF-AE Reticle / 2x-4x Focus Loupe Overlay
            ViewfinderOverlayView(
                engine: engine,
                isHUDHidden: engine.captureFormat.isVideo && isVideoHUDHidden,
                rotationAngle: orientationObserver.uiRotationAngle
            )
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
                .simultaneousGesture(viewfinderVerticalSwipeGesture)

            // Dual-Personality HUD
            let angle = orientationObserver.uiRotationAngle
            Group {
                if engine.captureFormat.isVideo {
                    if !isVideoHUDHidden {
                        VideoCinemaHUD(
                            engine: engine,
                            audioMonitor: engine.audioMonitor,
                            tentacleSync: engine.tentacleSync,
                            rotationAngle: angle,
                            onOpenPhotos: openPhotoGallery,
                            onOpenMonitoring: { showMonitoringLab = true }
                        )
                        .padding(.vertical, 10)
                        .transition(.opacity)
                    } else {
                        VStack {
                            Spacer()
                            Text("SWIPE TO SHOW HUD")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(.vulpesAmber.opacity(0.75))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(Color.vulpesHUD)
                                .clipShape(Capsule())
                                .rotationEffect(angle)
                                .padding(.bottom, 16)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        PhotoTopStatusBar(
                            engine: engine,
                            rotationAngle: angle,
                            onOpenMonitoring: { showMonitoringLab = true }
                        )

                        statusAndErrorBanners

                        Spacer()

                        if let qrPayload = engine.detectedQRCode, !engine.astro.isBlackoutEnabled {
                            QRCodeBannerView(
                                payload: qrPayload,
                                rotationAngle: angle,
                                onCopyFeedback: { message in
                                    engine.statusMessage = message
                                },
                                onDismiss: {
                                    engine.dismissDetectedQRCode()
                                }
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }

                        if engine.astro.isBlackoutEnabled {
                            AstroControlBar(engine: engine, rotationAngle: angle)
                        }

                        PhotoControlDeck(engine: engine, rotationAngle: angle, onOpenPhotos: openPhotoGallery)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                }
            }
            .colorMultiply(engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .white)

            // True Blackout Ultra-Low Brightness Dimming Veil (preserves touch interaction)
            if engine.astro.isBlackoutEnabled && engine.astro.extraDimmingOpacity > 0 {
                Color.black
                    .opacity(engine.astro.extraDimmingOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // Privacy Curtain: hides live viewfinder & last frame in iOS App Switcher / background
            if scenePhase != .active {
                Color.vulpesBlack
                    .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMonitoringLab) {
            MonitoringLabSheet(engine: engine)
        }
        .sheet(isPresented: $showLatestCapture) {
            LatestCaptureSheet(
                image: engine.lastCapturedImage,
                summary: engine.lastCapturedSummary,
                onOpenApplePhotos: openApplePhotosApp
            )
        }
    }

    @ViewBuilder
    private var statusAndErrorBanners: some View {
        if let status = engine.statusMessage {
            Text(status)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.vulpesAmber)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.vulpesHUD)
                .clipShape(Capsule())
        }

        if let error = engine.errorMessage {
            Text(error)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.85))
                .clipShape(Capsule())
                .onTapGesture {
                    engine.errorMessage = nil
                }
        }
    }

    /// Video Mode: Vertical swipe hides/shows all Cinema HUD elements (Swipe-to-Clear).
    private var viewfinderVerticalSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                if engine.captureFormat.isVideo,
                   abs(value.translation.height) > 55,
                   abs(value.translation.height) > abs(value.translation.width) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isVideoHUDHidden.toggle()
                    }
                    HapticsManager.shared.detent()
                }
            }
    }

    private func openPhotoGallery() {
        showLatestCapture = true
    }

    private func openApplePhotosApp() {
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url)
    }
}
