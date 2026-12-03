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
    @State private var verticalSwipeBaseEV: Float = 0
    @State private var verticalSwipeBaseShutterIdx: Int = 6
    @State private var lastVerticalTickStep: Int = 0
    @State private var swipeIndicatorText: String?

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
                isAstroMode: engine.astro.isBlackoutEnabled,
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

            // Transient vertical-swipe EV/Shutter HUD badge
            if let swipeText = swipeIndicatorText {
                Text(swipeText)
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(.vulpesAmber)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.vulpesHUD)
                    .overlay(Capsule().stroke(Color.vulpesActiveBorder, lineWidth: 1))
                    .clipShape(Capsule())
                    .rotationEffect(angle)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMonitoringLab) {
            MonitoringLabSheet(engine: engine)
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

    /// Photo Mode: Vertical swipe adjusts EV (Auto) or Shutter Speed (Manual) with Core Haptics ticks.
    /// Video Mode: Vertical swipe hides/shows all Cinema HUD elements (Swipe-to-Clear).
    private var viewfinderVerticalSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }

                if engine.captureFormat.isPhoto {
                    if lastVerticalTickStep == 0 && swipeIndicatorText == nil {
                        verticalSwipeBaseEV = engine.exposure.evBias
                        verticalSwipeBaseShutterIdx = ShutterSpeed.standardStops.firstIndex(of: engine.exposure.shutterSpeed) ?? 6
                    }

                    let delta = Float(-value.translation.height / 180.0)
                    if engine.exposure.isManualExposure {
                        let stopOffset = Int((delta * 6.0).rounded())
                        let newIdx = min(max(verticalSwipeBaseShutterIdx + stopOffset, 0), ShutterSpeed.standardStops.count - 1)
                        if newIdx != lastVerticalTickStep {
                            lastVerticalTickStep = newIdx
                            var updated = engine.exposure
                            updated.shutterSpeed = ShutterSpeed.standardStops[newIdx]
                            engine.updateExposure(updated)
                            HapticsManager.shared.tick()
                        }
                        swipeIndicatorText = "SHUTTER \(engine.exposure.shutterSpeed.displayString)"
                    } else {
                        let newEV = ExposureSettings.clamp(verticalSwipeBaseEV + delta * 3.0, min: -3.0, max: 3.0)
                        let step = Int((newEV * 3.0).rounded())
                        if step != lastVerticalTickStep {
                            lastVerticalTickStep = step
                            var updated = engine.exposure
                            updated.evBias = newEV
                            engine.updateExposure(updated)
                            HapticsManager.shared.tick()
                        }
                        swipeIndicatorText = String(format: "EV %+.1f", newEV)
                    }
                }
            }
            .onEnded { value in
                if engine.captureFormat.isVideo,
                   abs(value.translation.height) > 55,
                   abs(value.translation.height) > abs(value.translation.width) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isVideoHUDHidden.toggle()
                    }
                    HapticsManager.shared.detent()
                }
                lastVerticalTickStep = 0
                swipeIndicatorText = nil
            }
    }

    private func openPhotoGallery() {
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url)
    }
}
