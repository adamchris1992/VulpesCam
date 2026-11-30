import SwiftUI

struct ManualControlsSheet: View {
    @Binding var exposure: ExposureSettings
    let onApply: (ExposureSettings) -> Void

    @State private var shutterIndex: Int = 6 // 1/125s default

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Exposure: Shutter + ISO
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle(isOn: Binding(
                        get: { exposure.isManualExposure },
                        set: { newValue in
                            exposure.isManualExposure = newValue
                            onApply(exposure)
                        }
                    )) {
                        Text("MANUAL EXPOSURE")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.orange)
                    }
                }

                if exposure.isManualExposure {
                    HStack {
                        Text("SHUTTER: \(exposure.shutterSpeed.displayString)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(width: 130, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(shutterIndex) },
                                set: { newVal in
                                    let idx = min(max(Int(newVal.rounded()), 0), ShutterSpeed.standardStops.count - 1)
                                    shutterIndex = idx
                                    exposure.shutterSpeed = ShutterSpeed.standardStops[idx]
                                    onApply(exposure)
                                }
                            ),
                            in: 0...Double(ShutterSpeed.standardStops.count - 1),
                            step: 1
                        )
                        .tint(.orange)
                    }

                    HStack {
                        Text("ISO: \(Int(exposure.iso))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(width: 130, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(exposure.iso) },
                                set: { newVal in
                                    exposure.iso = Float(newVal)
                                    onApply(exposure)
                                }
                            ),
                            in: Double(ExposureSettings.minISO)...Double(ExposureSettings.maxISO)
                        )
                        .tint(.orange)
                    }
                }
            }

            Divider().background(Color.white.opacity(0.2))

            // White Balance: 2000K-10000K + Tint -150..+150
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { exposure.isManualWhiteBalance },
                    set: { newValue in
                        exposure.isManualWhiteBalance = newValue
                        onApply(exposure)
                    }
                )) {
                    Text("MANUAL WHITE BALANCE")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.orange)
                }

                if exposure.isManualWhiteBalance {
                    HStack {
                        Text("TEMP: \(Int(exposure.whiteBalanceKelvin))K")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(width: 130, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(exposure.whiteBalanceKelvin) },
                                set: { newVal in
                                    exposure.whiteBalanceKelvin = Float(newVal)
                                    onApply(exposure)
                                }
                            ),
                            in: Double(ExposureSettings.minKelvin)...Double(ExposureSettings.maxKelvin)
                        )
                        .tint(.orange)
                    }

                    HStack {
                        Text("TINT: \(Int(exposure.whiteBalanceTint))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(width: 130, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(exposure.whiteBalanceTint) },
                                set: { newVal in
                                    exposure.whiteBalanceTint = Float(newVal)
                                    onApply(exposure)
                                }
                            ),
                            in: Double(ExposureSettings.minTint)...Double(ExposureSettings.maxTint)
                        )
                        .tint(.orange)
                    }
                }
            }

            Divider().background(Color.white.opacity(0.2))

            // Focus Position: 0.0 to 1.0
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { exposure.isManualFocus },
                    set: { newValue in
                        exposure.isManualFocus = newValue
                        onApply(exposure)
                    }
                )) {
                    Text("MANUAL FOCUS")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.orange)
                }

                if exposure.isManualFocus {
                    HStack {
                        Text(String(format: "POS: %.2f", exposure.focusPosition))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(width: 130, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(exposure.focusPosition) },
                                set: { newVal in
                                    exposure.focusPosition = Float(newVal)
                                    onApply(exposure)
                                }
                            ),
                            in: Double(ExposureSettings.minFocus)...Double(ExposureSettings.maxFocus)
                        )
                        .tint(.orange)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.85))
        .cornerRadius(16)
        .padding(.horizontal, 12)
        .onAppear {
            if let idx = ShutterSpeed.standardStops.firstIndex(of: exposure.shutterSpeed) {
                shutterIndex = idx
            }
        }
    }
}
