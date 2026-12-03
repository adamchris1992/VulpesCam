import SwiftUI

/// Disciplined, low-clutter Photo Mode Bottom Dock:
/// - Contextual tick ruler / thumb-wheel shown ONLY when a parameter is actively selected
/// - Evenly spaced Pro Control pills (AUTO/M, SHUTTER, ISO, WB, FOCUS, EV) with zero edge clipping
/// - Clean Lens & Macro row
/// - Centered PHOTO / VIDEO switcher
/// - Balanced primary shutter row (Thumbnail | Two-Stage Shutter | Reset)
struct PhotoControlDeck: View {
    @ObservedObject var engine: CameraEngine
    var rotationAngle: Angle = .zero
    @State private var activeParameter: ManualParameter?
    @State private var lastFocusTickStep: Int = 0
    @State private var isPressingShutter = false
    @State private var isShutterRingFlashing = false
    @State private var shutterRingScale: CGFloat = 1.0
    @State private var shutterFlashTask: Task<Void, Never>?

    let onOpenPhotos: () -> Void

    private let orderedParameters: [ManualParameter] = [.shutter, .iso, .wb, .focus, .ev]
    private var isLandscape: Bool { abs(rotationAngle.degrees) == 90 }

    var body: some View {
        VStack(spacing: 7) {
            // Contextual Tick Ruler / Thumb-Wheel (Progressive Disclosure)
            if let param = activeParameter {
                contextualAdjustmentBar(for: param)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Pro Controls Pill Bar:
            // Auto Mode: shows only AUTO and EV
            // Manual Mode: expands SHUTTER, ISO, WB, FOCUS, EV
            HStack(spacing: 6) {
                let isManual = engine.exposure.requiresPhysicalSensor
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if isManual {
                            engine.resetAllToAuto()
                            if activeParameter != .ev {
                                activeParameter = nil
                            }
                        } else {
                            var updated = engine.exposure
                            updated.isManualExposure = true
                            engine.updateExposure(updated)
                            activeParameter = .shutter
                            HapticsManager.shared.detent()
                        }
                    }
                } label: {
                    Text(isManual ? "M" : "AUTO")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 12)
                        .frame(height: VulpesMetrics.pillHeight)
                        .background(isManual ? Color.vulpesAmber : Color.vulpesHUD)
                        .foregroundColor(isManual ? .black : .vulpesAmber)
                        .overlay(Capsule().stroke(isManual ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                        .clipShape(Capsule())
                        .rotationEffect(rotationAngle)
                        .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }

                if isManual {
                    HStack(spacing: 5) {
                        ForEach(orderedParameters) { param in
                            parameterPill(for: param)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                } else {
                    parameterPill(for: .ev, expandToFill: false)
                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, isLandscape && engine.exposure.requiresPhysicalSensor ? 10 : 0)
            .padding(.horizontal, VulpesMetrics.horizontalMargin)

            // Lens & Macro Row (Back camera only)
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

            // PHOTO / VIDEO Mode Switcher
            CaptureFormatBar(
                selectedMode: engine.captureFormat.mode,
                rotationAngle: rotationAngle,
                onSelectMode: { engine.setCaptureMode($0) }
            )

            // Primary Shutter Row (Bottom-left: RESET | Center: Shutter | Bottom-right: Selfie + Gallery)
            HStack(alignment: .bottom) {
                // Bottom-left: Reset / AF-AE Lock Indicator
                Button {
                    engine.resetAllToAuto()
                    activeParameter = nil
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: engine.isHalfPressLocked ? "lock.fill" : "arrow.counterclockwise")
                            .font(.system(size: 16, weight: .semibold))
                        Text(engine.isHalfPressLocked ? "LOCK" : "RESET")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundColor(engine.isHalfPressLocked ? .vulpesAmber : .vulpesMuted)
                    .frame(width: 46, height: 46)
                    .rotationEffect(rotationAngle)
                }
                .accessibilityLabel("Reset Manual Settings")

                Spacer()

                // Two-Stage Shutter Button
                twoStageShutterButton
                    .rotationEffect(rotationAngle)

                Spacer()

                // Bottom-right: Selfie Swap above Gallery Thumbnail Well
                VStack(spacing: 6) {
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
                                .frame(width: 46, height: 46)
                            if let thumb = engine.lastCapturedThumbnail {
                                Image(uiImage: thumb)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())
                            } else {
                                Image(systemName: "photo.on.rectangle")
                                    .font(.system(size: 16))
                                    .foregroundColor(.white.opacity(0.8))
                            }
                        }
                        .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                        .rotationEffect(rotationAngle)
                        .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                    }
                    .accessibilityLabel("Open Apple Photos")
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 2)
        }
    }

    private func parameterPill(for param: ManualParameter, expandToFill: Bool = true) -> some View {
        let isSelected = activeParameter == param
        let isManual = isParameterManual(param)
        let titleText = isManual ? valueLabel(for: param) : param.rawValue

        return Text(titleText)
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, expandToFill ? 4 : 12)
            .frame(maxWidth: expandToFill ? .infinity : nil)
            .frame(height: VulpesMetrics.pillHeight)
            .background(isSelected ? Color.vulpesAmber : Color.vulpesHUD)
            .foregroundColor(isSelected ? .black : (isManual ? .vulpesAmber : .white))
            .overlay(
                Capsule().stroke(
                    isSelected ? Color.vulpesAmber : (isManual ? Color.vulpesActiveBorder : Color.vulpesBorder),
                    lineWidth: 1
                )
            )
            .clipShape(Capsule())
            .rotationEffect(rotationAngle)
            .frame(minHeight: VulpesMetrics.minHitTarget)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                engine.resetParameterToAuto(param)
                if activeParameter == param {
                    activeParameter = nil
                }
            }
            .onTapGesture(count: 1) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    activeParameter = (activeParameter == param) ? nil : param
                }
                HapticsManager.shared.tick()
            }
    }

    @ViewBuilder
    private func contextualAdjustmentBar(for param: ManualParameter) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(param.rawValue) · \(valueLabel(for: param))")
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(.vulpesAmber)
                Spacer()
                Text("DOUBLE-TAP PILL FOR AUTO")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.vulpesMuted)
            }

            if param == .focus {
                focusTickRuler
            } else {
                Slider(
                    value: bindingForParameter(param),
                    in: rangeForParameter(param)
                )
                .tint(.vulpesAmber)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.vulpesHUD)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, VulpesMetrics.horizontalMargin)
    }

    private var focusTickRuler: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.black.opacity(0.45))

                HStack(spacing: 0) {
                    ForEach(0..<21, id: \.self) { idx in
                        Rectangle()
                            .fill(idx == 10 ? Color.vulpesAmber : Color.white.opacity(0.32))
                            .frame(width: 1, height: idx % 5 == 0 ? 12 : 6)
                        if idx < 20 { Spacer(minLength: 0) }
                    }
                }
                .padding(.horizontal, 8)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.vulpesAmber)
                    .frame(width: 3, height: 20)
                    .offset(x: CGFloat(engine.exposure.focusPosition) * max(geo.size.width - 10, 1) + 4)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let norm = Float(min(max(value.location.x / max(geo.size.width, 1), 0), 1))
                        var updated = engine.exposure
                        updated.isManualFocus = true
                        updated.focusPosition = norm
                        engine.updateExposure(updated)
                        engine.setFocusLoupe(active: true)

                        let step = Int(norm * 24)
                        if step != lastFocusTickStep {
                            lastFocusTickStep = step
                            HapticsManager.shared.tick()
                        }
                    }
                    .onEnded { _ in
                        engine.setFocusLoupe(active: false)
                    }
            )
        }
        .frame(height: 28)
    }

    private var twoStageShutterButton: some View {
        let accentColor: Color = engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .vulpesAmber
        let ringActive = engine.isHalfPressLocked || isShutterRingFlashing

        return ZStack {
            Circle()
                .strokeBorder(ringActive ? accentColor : Color.white, lineWidth: 3)
                .frame(width: 72, height: 72)
                .scaleEffect(shutterRingScale)

            if engine.isBulbCapturing {
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(accentColor)
                        .frame(width: 24, height: 24)
                    Text(String(format: "%.1fs", engine.bulbElapsedSeconds))
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(accentColor)
                }
            } else {
                Circle()
                    .fill(isPressingShutter ? accentColor : Color.white)
                    .frame(width: isPressingShutter ? 54 : 58, height: isPressingShutter ? 54 : 58)
            }
        }
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressingShutter {
                        isPressingShutter = true
                        engine.beginShutterHalfPress()
                    }
                }
                .onEnded { _ in
                    isPressingShutter = false
                    engine.completeShutterPress()
                }
        )
        .onChange(of: engine.shutterBlinkTrigger) { _, _ in
            shutterFlashTask?.cancel()
            var resetTx = Transaction()
            resetTx.disablesAnimations = true
            withTransaction(resetTx) {
                shutterRingScale = 0.92
                isShutterRingFlashing = true
            }
            withAnimation(.spring(response: 0.18, dampingFraction: 0.75)) {
                shutterRingScale = 1.0
            }
            shutterFlashTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.18, dampingFraction: 0.75)) {
                    isShutterRingFlashing = false
                }
            }
        }
        .accessibilityLabel("Shutter")
    }

    private func isParameterManual(_ param: ManualParameter) -> Bool {
        switch param {
        case .ev: return abs(engine.exposure.evBias) > 0.05
        case .shutter, .iso: return engine.exposure.isManualExposure
        case .wb: return engine.exposure.isManualWhiteBalance
        case .focus: return engine.exposure.isManualFocus
        }
    }

    private func valueLabel(for param: ManualParameter) -> String {
        switch param {
        case .ev:
            return String(format: "%+.1f", engine.exposure.evBias)
        case .shutter:
            return engine.exposure.isManualExposure ? engine.exposure.shutterSpeed.compactFractionString : "AUTO"
        case .iso:
            return engine.exposure.isManualExposure ? "\(Int(engine.exposure.iso))" : "AUTO"
        case .wb:
            return engine.exposure.isManualWhiteBalance ? "\(Int(engine.exposure.whiteBalanceKelvin))K" : "AUTO"
        case .focus:
            return engine.exposure.isManualFocus ? String(format: "%.2f", engine.exposure.focusPosition) : "AUTO"
        }
    }

    private func rangeForParameter(_ param: ManualParameter) -> ClosedRange<Double> {
        switch param {
        case .ev: return -3.0...3.0
        case .shutter: return 0.0...Double(ShutterSpeed.standardStops.count - 1)
        case .iso: return Double(ExposureSettings.minISO)...Double(ExposureSettings.maxISO)
        case .wb: return Double(ExposureSettings.minKelvin)...Double(ExposureSettings.maxKelvin)
        case .focus: return 0.0...1.0
        }
    }

    private func bindingForParameter(_ param: ManualParameter) -> Binding<Double> {
        Binding<Double>(
            get: {
                switch param {
                case .ev:
                    return Double(engine.exposure.evBias)
                case .shutter:
                    let idx = ShutterSpeed.standardStops.firstIndex(of: engine.exposure.shutterSpeed) ?? 6
                    return Double(idx)
                case .iso:
                    return Double(engine.exposure.iso)
                case .wb:
                    return Double(engine.exposure.whiteBalanceKelvin)
                case .focus:
                    return Double(engine.exposure.focusPosition)
                }
            },
            set: { newVal in
                var updated = engine.exposure
                switch param {
                case .ev:
                    updated.isManualExposure = false
                    updated.evBias = Float(newVal)
                case .shutter:
                    let idx = min(max(Int(newVal.rounded()), 0), ShutterSpeed.standardStops.count - 1)
                    updated.isManualExposure = true
                    updated.shutterSpeed = ShutterSpeed.standardStops[idx]
                case .iso:
                    updated.isManualExposure = true
                    updated.iso = Float(newVal)
                case .wb:
                    updated.isManualWhiteBalance = true
                    updated.whiteBalanceKelvin = Float(newVal)
                case .focus:
                    updated.isManualFocus = true
                    updated.focusPosition = Float(newVal)
                }
                HapticsManager.shared.tick()
                engine.updateExposure(updated)
            }
        )
    }
}
