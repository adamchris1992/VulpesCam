import SwiftUI

/// Video Mode Cinema HUD:
/// - Top Telemetry Strip: FPS (23.98–240), SHUTTER (180° lock / fraction), ISO (* native base),
///   WB/TINT, CODEC/RES, TIMECODE (Run Record, TOD, Tentacle Sync BLE), Flash/Torch
/// - Monitoring & Ergonomics: Dual stereo PPM/VU meters (-40dB to 0dB) with mic source & gain slider,
///   live HH:MM:SS storage remaining countdown, and Stealth Orientation Lock.
struct VideoCinemaHUD: View {
    @ObservedObject var engine: CameraEngine
    @ObservedObject var audioMonitor: AudioMonitorService
    @ObservedObject var tentacleSync: TentacleSyncService
    var rotationAngle: Angle = .zero

    @State private var expandedDrawer: CinemaDrawer?
    let onOpenPhotos: () -> Void
    var onOpenMonitoring: (() -> Void)? = nil

    private var isLandscape: Bool { abs(rotationAngle.degrees) == 90 }

    enum CinemaDrawer {
        case audio
        case isoWB
    }

    var body: some View {
        ZStack {
            if isLandscape {
                GeometryReader { geo in
                    let railLength = max(geo.size.height - 250, 300)
                    let topEdgeX: CGFloat = rotationAngle.degrees > 0 ? (geo.size.width - 46) : 46
                    VStack(spacing: 6) {
                        topTelemetryStrip
                        HStack(spacing: 8) {
                            timecodeStorageLockRow
                            audioMeterButton
                                .frame(width: 140)
                        }
                    }
                    .frame(width: railLength)
                    .rotationEffect(rotationAngle)
                    .position(x: topEdgeX, y: max(geo.size.height * 0.36, 170))
                }
            }

            VStack(spacing: 8) {
                if !isLandscape {
                    // Top Telemetry Strip
                    topTelemetryStrip

                    // Timecode + Storage Countdown + Stealth Orientation Lock Row
                    timecodeStorageLockRow
                        .padding(.horizontal, 12)
                }

                Spacer()

                // Expandable Audio or ISO/WB Drawer
                if expandedDrawer == .audio {
                    audioMixerDrawer
                } else if expandedDrawer == .isoWB {
                    isoAndWBDrawer
                }

                if !isLandscape {
                    audioMeterButton
                        .padding(.horizontal, 12)
                }

                // Lens Switcher Row (Back camera only)
                if !engine.isFrontCamera {
                    LensSelectorBar(
                        selectedLens: engine.selectedLens,
                        displayZoomFactor: engine.displayZoomFactor,
                        macroMode: engine.macroMode,
                        rotationAngle: rotationAngle,
                        onSelectLens: { engine.selectLens($0) },
                        onSelectMacroMode: { engine.setMacroMode($0) }
                    )
                }

                // PHOTO / VIDEO Mode Switch
                CaptureFormatBar(
                    selectedMode: engine.captureFormat.mode,
                    rotationAngle: rotationAngle,
                    onSelectMode: { engine.setCaptureMode($0) }
                )

                // Bottom Action Row: EXP | Record Button | Selfie + Gallery
                bottomThumbControls
                    .padding(.top, 2)
            }
        }
    }

    private var timecodeStorageLockRow: some View {
        HStack(spacing: 8) {
            // Timecode Pill
            Menu {
                ForEach(TimecodeMode.allCases) { mode in
                    Button {
                        engine.setTimecodeMode(mode)
                    } label: {
                        HStack {
                            Text(mode.rawValue)
                            if engine.timecodeMode == mode { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(engine.isRecordingVideo ? Color.red : Color.vulpesAmber)
                        .frame(width: 6, height: 6)
                    Text(engine.timecodeString)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                    Text(engine.timecodeMode == .tentacleSync ? tentacleSync.statusLabel : engine.timecodeMode.rawValue)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(.vulpesAmber)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.vulpesHUD)
                .foregroundColor(.white)
                .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
                .clipShape(Capsule())
            }

            Spacer(minLength: 4)

            // Live Storage Countdown (HH:MM:SS)
            HStack(spacing: 4) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 10))
                    .foregroundColor(.vulpesAmber)
                Text(engine.storageCountdown)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.vulpesHUD)
            .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
            .clipShape(Capsule())

            // Stealth Orientation Lock (16:9 Horizontal while holding phone vertically)
            Button {
                engine.toggleStealthOrientationLock()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: engine.stealthOrientationLock ? "rectangle.fill" : "rectangle")
                        .font(.system(size: 10, weight: .bold))
                    Text("16:9 LOCK")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(engine.stealthOrientationLock ? Color.vulpesAmber : Color.vulpesHUD)
                .foregroundColor(engine.stealthOrientationLock ? .black : .white)
                .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
                .clipShape(Capsule())
            }
        }
    }

    private var audioMeterButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                expandedDrawer = (expandedDrawer == .audio) ? nil : .audio
            }
            HapticsManager.shared.tick()
        } label: {
            StereoAudioMeterView(
                leftDB: audioMonitor.leftDB,
                rightDB: audioMonitor.rightDB,
                leftPeak: audioMonitor.leftPeakDB,
                rightPeak: audioMonitor.rightPeakDB
            )
        }
    }

    private var bottomThumbControls: some View {
        HStack(alignment: .bottom) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expandedDrawer = (expandedDrawer == .isoWB) ? nil : .isoWB
                }
                HapticsManager.shared.tick()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "dial.high")
                        .font(.system(size: 20))
                    Text("EXP")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundColor(expandedDrawer == .isoWB ? .vulpesAmber : .white)
                .frame(width: 50, height: 50)
                .rotationEffect(rotationAngle)
            }

            Spacer()

            // Cinema Record Button
            Button {
                engine.toggleVideoRecording()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 3)
                        .frame(width: 74, height: 74)
                    RoundedRectangle(cornerRadius: engine.isRecordingVideo ? 6 : 30)
                        .fill(Color.red)
                        .frame(
                            width: engine.isRecordingVideo ? 28 : 58,
                            height: engine.isRecordingVideo ? 28 : 58
                        )
                }
                .rotationEffect(rotationAngle)
            }

            Spacer()

            // Bottom-right: Selfie Swap above Gallery Thumbnail Well
            VStack(spacing: 10) {
                Button {
                    engine.toggleCameraPosition()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(engine.isFrontCamera ? .vulpesAmber : .white)
                        .frame(width: 40, height: 40)
                        .background(Color.vulpesHUD)
                        .overlay(Circle().stroke(engine.isFrontCamera ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                        .clipShape(Circle())
                        .rotationEffect(rotationAngle)
                        .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }
                .accessibilityLabel("Switch Front or Back Camera")

                Button {
                    onOpenPhotos()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.vulpesHUD)
                            .frame(width: 50, height: 50)
                        if let thumb = engine.lastCapturedThumbnail {
                            Image(uiImage: thumb)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 48, height: 48)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "film")
                                .font(.system(size: 18))
                                .foregroundColor(.vulpesAmber)
                        }
                    }
                    .overlay(Circle().stroke(Color.vulpesBorder, lineWidth: 1.5))
                    .rotationEffect(rotationAngle)
                }
                .accessibilityLabel("Open Apple Photos")
            }
        }
        .padding(.horizontal, 28)
    }

    private var topTelemetryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                PresetBankMenu(engine: engine, rotationAngle: isLandscape ? .zero : rotationAngle)

                // FPS Pill
                Menu {
                    let allowedFPS: [VideoFrameRate] = engine.isFrontCamera
                        ? [.fps24, .fps30, .fps60]
                        : VideoFrameRate.allCases
                    ForEach(allowedFPS) { fps in
                        Button {
                            engine.setVideoFrameRate(fps)
                        } label: {
                            HStack {
                                Text("\(fps.label) fps")
                                if engine.videoFrameRate == fps { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    telemetryPill(title: "FPS", value: engine.videoFrameRate.label, highlight: true)
                }

                // SHUTTER Pill (180° Lock vs Fraction)
                Button {
                    var updated = engine.exposure
                    updated.isShutterAngleLocked.toggle()
                    updated.isManualExposure = true
                    if updated.isShutterAngleLocked {
                        updated.shutterSpeed = ShutterSpeed.fromShutterAngle(
                            updated.shutterAngleDegrees,
                            fps: engine.videoFrameRate.rawValue
                        )
                    }
                    engine.updateExposure(updated)
                    HapticsManager.shared.detent()
                } label: {
                    let shutterText = engine.exposure.isShutterAngleLocked
                        ? "180° (\(engine.exposure.shutterSpeed.compactFractionString))"
                        : engine.exposure.shutterSpeed.compactFractionString
                    telemetryPill(title: "SHUTTER", value: shutterText, highlight: engine.exposure.isShutterAngleLocked)
                }

                // ISO Pill (Native Base ISO marked with *)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        expandedDrawer = (expandedDrawer == .isoWB) ? nil : .isoWB
                    }
                } label: {
                    let isoInt = Int(engine.exposure.iso.rounded())
                    let star = ExposureSettings.isNativeBaseISO(engine.exposure.iso) ? "*" : ""
                    telemetryPill(title: "ISO", value: "\(isoInt)\(star)", highlight: ExposureSettings.isNativeBaseISO(engine.exposure.iso))
                }

                // WB / TINT Pill
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        expandedDrawer = (expandedDrawer == .isoWB) ? nil : .isoWB
                    }
                } label: {
                    let tintSign = engine.exposure.whiteBalanceTint >= 0 ? "+" : ""
                    telemetryPill(
                        title: "WB",
                        value: "\(Int(engine.exposure.whiteBalanceKelvin))K \(tintSign)\(Int(engine.exposure.whiteBalanceTint))",
                        highlight: engine.exposure.isManualWhiteBalance
                    )
                }

                // CODEC / RES Pill
                Menu {
                    let allowedCodecs: [VideoCodecPreset] = engine.isFrontCamera
                        ? [.hevc10Bit, .openGate43]
                        : VideoCodecPreset.allCases
                    ForEach(allowedCodecs) { preset in
                        Button {
                            engine.setVideoCodecPreset(preset)
                        } label: {
                            HStack {
                                Text(preset.rawValue)
                                if engine.videoCodecPreset == preset { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    telemetryPill(title: "CODEC", value: engine.videoCodecPreset.shortLabel, highlight: true)
                }

                // Flash / Torch Toggle
                Button {
                    engine.cycleFlashMode()
                } label: {
                    telemetryPill(title: "TORCH", value: engine.flashMode.rawValue, highlight: engine.flashMode == .on)
                }

                // Stage 3 Monitoring & Color Lab Pill
                if let onOpenMonitoring {
                    let assistActive = engine.monitoring.focusPeakingEnabled ||
                        engine.monitoring.falseColorEnabled ||
                        engine.monitoring.zebrasEnabled ||
                        engine.monitoring.activeLUTName != nil ||
                        engine.monitoring.colorProfile == .appleLog
                    Button {
                        onOpenMonitoring()
                    } label: {
                        telemetryPill(
                            title: "COLOR",
                            value: engine.monitoring.activeLUTName != nil ? "LUT" : engine.monitoring.colorProfile.rawValue,
                            highlight: assistActive
                        )
                    }
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func telemetryPill(title: String, value: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(.vulpesAmber.opacity(0.85))
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(highlight ? .vulpesAmber : .white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.vulpesHUD)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var audioMixerDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AUDIO SOURCE & GAIN")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                Spacer()
                Menu {
                    ForEach(audioMonitor.availableInputs) { src in
                        Button {
                            audioMonitor.selectInput(uid: src.uid)
                        } label: {
                            HStack {
                                Text(src.name)
                                if audioMonitor.selectedInputUID == src.uid {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(audioMonitor.availableInputs.first(where: { $0.uid == audioMonitor.selectedInputUID })?.name ?? "Built-in Mic")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black)
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Text("GAIN")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                Slider(
                    value: Binding(
                        get: { Double(audioMonitor.inputGain) },
                        set: { audioMonitor.setInputGain(Float($0)) }
                    ),
                    in: 0.0...1.0
                )
                .tint(.vulpesAmber)
                Text("\(Int(audioMonitor.inputGain * 100))%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(10)
        .background(Color.vulpesHUD)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
    }

    private var isoAndWBDrawer: some View {
        VStack(spacing: 8) {
            // Native Base ISO Quick Chips + Slider
            HStack(spacing: 5) {
                Text("ISO")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                ForEach(ExposureSettings.nativeBaseISOs, id: \.self) { base in
                    let active = abs(engine.exposure.iso - base) < 3.0
                    Button {
                        var updated = engine.exposure
                        updated.isManualExposure = true
                        updated.iso = base
                        engine.updateExposure(updated)
                        HapticsManager.shared.detent()
                    } label: {
                        Text("\(Int(base))*")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(active ? Color.vulpesAmber : Color.black)
                            .foregroundColor(active ? .black : .white)
                            .clipShape(Capsule())
                    }
                }
                Spacer()
            }

            // WB Kelvin + Tint
            HStack(spacing: 8) {
                Text("WB \(Int(engine.exposure.whiteBalanceKelvin))K")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                    .frame(width: 72, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(engine.exposure.whiteBalanceKelvin) },
                        set: {
                            var updated = engine.exposure
                            updated.isManualWhiteBalance = true
                            updated.whiteBalanceKelvin = Float($0)
                            engine.updateExposure(updated)
                        }
                    ),
                    in: Double(ExposureSettings.minKelvin)...Double(ExposureSettings.maxKelvin)
                )
                .tint(.vulpesAmber)
            }

            HStack(spacing: 8) {
                Text("TINT \(Int(engine.exposure.whiteBalanceTint))")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                    .frame(width: 72, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(engine.exposure.whiteBalanceTint) },
                        set: {
                            var updated = engine.exposure
                            updated.isManualWhiteBalance = true
                            updated.whiteBalanceTint = Float($0)
                            engine.updateExposure(updated)
                        }
                    ),
                    in: Double(ExposureSettings.minTint)...Double(ExposureSettings.maxTint)
                )
                .tint(.vulpesAmber)
            }
        }
        .padding(10)
        .background(Color.vulpesHUD)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
    }
}

/// Dual stereo PPM/VU audio meter (-40dB to 0dB).
struct StereoAudioMeterView: View {
    let leftDB: Float
    let rightDB: Float
    let leftPeak: Float
    let rightPeak: Float

    var body: some View {
        VStack(spacing: 3) {
            meterRow(label: "L", db: leftDB, peak: leftPeak)
            meterRow(label: "R", db: rightDB, peak: rightPeak)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.vulpesHUD)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func meterRow(label: String, db: Float, peak: Float) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(.vulpesAmber)
                .frame(width: 10)

            GeometryReader { geo in
                let norm = CGFloat(min(max((db + 40.0) / 40.0, 0), 1))
                let peakNorm = CGFloat(min(max((peak + 40.0) / 40.0, 0), 1))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(0.12))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(
                            LinearGradient(
                                colors: [.green, .vulpesAmber, .red],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * norm)
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2)
                        .offset(x: max(geo.size.width * peakNorm - 2, 0))
                }
            }
            .frame(height: 5)

            Text(String(format: "%3.0fdB", db))
                .font(.system(size: 8, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.75))
                .frame(width: 34, alignment: .trailing)
        }
    }
}
