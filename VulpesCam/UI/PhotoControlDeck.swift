import SwiftUI

/// Photo Mode Bottom Control Deck:
/// - AUTO / M toggle
/// - Interactive parameter strip (tap -> horizontal thumb-wheel; double-tap -> reset to Auto)
/// - Focus dial horizontal swipe with automatic 2x/4x PiP Focus Loupe
/// - Lens switcher row
/// - Circular thumbnail well + Two-stage shutter button + PHOTO/VIDEO switch
struct PhotoControlDeck: View {
    @ObservedObject var engine: CameraEngine
    @State private var activeParameter: ManualParameter?
    @State private var lastTickStep: Int = 0
    @State private var isPressingShutter = false

    let onOpenPhotos: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            // Horizontal Thumb-Wheel when a parameter is selected
            if let param = activeParameter {
                parameterThumbWheel(for: param)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Focus Dial (Horizontal swipe activates 2x/4x PiP Focus Loupe)
            focusDialStrip

            // AUTO / M Toggle + Interactive Parameter Strip
            HStack(spacing: 6) {
                Button {
                    if engine.exposure.requiresPhysicalSensor {
                        engine.resetAllToAuto()
                        activeParameter = nil
                    } else {
                        var updated = engine.exposure
                        updated.isManualExposure = true
                        engine.updateExposure(updated)
                        activeParameter = .shutter
                        HapticsManager.shared.detent()
                    }
                } label: {
                    Text(engine.exposure.requiresPhysicalSensor ? "M" : "AUTO")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(engine.exposure.requiresPhysicalSensor ? Color.vulpesAmber : Color.vulpesHUD)
                        .foregroundColor(engine.exposure.requiresPhysicalSensor ? .black : .vulpesAmber)
                        .overlay(
                            Capsule().stroke(Color.vulpesAmber, lineWidth: 1)
                        )
                        .clipShape(Capsule())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ManualParameter.allCases) { param in
                            parameterPill(for: param)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)

            // Lens Switcher Row
            LensSelectorBar(
                selectedLens: engine.selectedLens,
                displayZoomFactor: engine.displayZoomFactor,
                macroMode: engine.macroMode,
                onSelectLens: { engine.selectLens($0) },
                onSelectMacroMode: { engine.setMacroMode($0) }
            )

            // PHOTO / VIDEO Switch
            CaptureFormatBar(
                selectedMode: engine.captureFormat.mode,
                onSelectMode: { engine.setCaptureMode($0) }
            )

            // Bottom Row: Circular Thumbnail Well | Two-Stage Shutter | Mode/Status
            HStack(spacing: 42) {
                // Circular Thumbnail Well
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
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 18))
                                .foregroundColor(.vulpesAmber)
                        }
                    }
                    .overlay(Circle().stroke(Color.vulpesBorder, lineWidth: 1.5))
                }
                .accessibilityLabel("Open Apple Photos")

                // Two-Stage Shutter Button
                twoStageShutterButton

                // Quick Reset / Auto Balance indicator
                Button {
                    engine.resetAllToAuto()
                    activeParameter = nil
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: engine.isHalfPressLocked ? "lock.fill" : "dial.medium")
                            .font(.system(size: 20))
                        Text(engine.isHalfPressLocked ? "AF/AE" : "RESET")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(engine.isHalfPressLocked ? .vulpesAmber : .white.opacity(0.85))
                    .frame(width: 50)
                }
            }
            .padding(.top, 2)
        }
    }

    private func parameterPill(for param: ManualParameter) -> some View {
        let isSelected = activeParameter == param
        let isManual = isParameterManual(param)
        return Text("\(param.rawValue) \(valueLabel(for: param))")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(isSelected ? Color.vulpesAmber : Color.vulpesHUD)
            .foregroundColor(isSelected ? .black : (isManual ? .vulpesAmber : .white))
            .overlay(
                Capsule().stroke(isManual ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1)
            )
            .clipShape(Capsule())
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

    private var focusDialStrip: some View {
        HStack(spacing: 8) {
            Text("MF")
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundColor(engine.exposure.isManualFocus ? .vulpesAmber : .white.opacity(0.65))

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.vulpesHUD)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.vulpesBorder, lineWidth: 1))

                    HStack(spacing: 0) {
                        ForEach(0..<19, id: \.self) { idx in
                            Rectangle()
                                .fill(idx == 9 ? Color.vulpesAmber : Color.white.opacity(0.35))
                                .frame(width: 1, height: idx % 3 == 0 ? 10 : 5)
                            if idx < 18 { Spacer(minLength: 0) }
                        }
                    }
                    .padding(.horizontal, 6)

                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.vulpesAmber)
                        .frame(width: 4, height: 18)
                        .offset(x: CGFloat(engine.exposure.focusPosition) * max(geo.size.width - 8, 1) + 2)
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
                            if step != lastTickStep {
                                lastTickStep = step
                                HapticsManager.shared.tick()
                            }
                        }
                        .onEnded { _ in
                            engine.setFocusLoupe(active: false)
                        }
                )
            }
            .frame(height: 22)

            Text(String(format: "%.2f", engine.exposure.focusPosition))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.vulpesAmber)
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func parameterThumbWheel(for param: ManualParameter) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text("\(param.rawValue): \(valueLabel(for: param))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.vulpesAmber)
                Spacer()
                Text("2x TAP TO AUTO")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }

            Slider(
                value: bindingForParameter(param),
                in: rangeForParameter(param)
            )
            .tint(.vulpesAmber)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.vulpesHUD)
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(Color.vulpesBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
    }

    private var twoStageShutterButton: some View {
        ZStack {
            Circle()
                .strokeBorder(engine.isHalfPressLocked ? Color.vulpesAmber : Color.white, lineWidth: 3)
                .frame(width: 74, height: 74)

            if engine.isBulbCapturing {
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.vulpesAmber)
                        .frame(width: 24, height: 24)
                    Text(String(format: "%.1fs", engine.bulbElapsedSeconds))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.vulpesAmber)
                }
            } else {
                Circle()
                    .fill(isPressingShutter ? Color.vulpesAmber : Color.white)
                    .frame(width: isPressingShutter ? 54 : 60, height: isPressingShutter ? 54 : 60)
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
            return engine.exposure.isManualFocus ? String(format: "%.2f", engine.exposure.focusPosition) : "AF"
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
