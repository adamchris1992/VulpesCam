import SwiftUI

/// Top-bar rapid-recall button for Custom Shooting Banks (C1 / C2 / C3) and Astro Blackout Mode.
/// Opens a scrollable sheet so all banks, save actions, and Astro controls scroll smoothly in portrait & landscape.
struct PresetBankMenu: View {
    @ObservedObject var engine: CameraEngine
    var rotationAngle: Angle = .zero
    @State private var showSheet = false

    private var accent: Color {
        engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .vulpesAmber
    }

    var body: some View {
        let isActive = engine.activePresetBank != nil || engine.astro.isBlackoutEnabled
        Button {
            showSheet = true
            HapticsManager.shared.tick()
        } label: {
            HStack(spacing: 3) {
                if engine.astro.isBlackoutEnabled {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(engine.activePresetBank?.rawValue ?? "C1-3")
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 9)
            .frame(height: VulpesMetrics.pillHeight)
            .background(isActive ? accent : Color.vulpesHUD)
            .foregroundColor(isActive ? .black : .white)
            .overlay(Capsule().stroke(isActive ? accent : Color.vulpesBorder, lineWidth: 1))
            .clipShape(Capsule())
            .rotationEffect(rotationAngle)
            .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
        }
        .accessibilityLabel("Custom Shooting Banks")
        .sheet(isPresented: $showSheet) {
            PresetBankSheet(engine: engine)
        }
    }
}

struct PresetBankSheet: View {
    @ObservedObject var engine: CameraEngine
    @Environment(\.dismiss) private var dismiss

    private var accent: Color {
        engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .vulpesAmber
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Shooting Banks (Tap Active Bank to Turn Off)") {
                    ForEach(PresetBankID.allCases) { bank in
                        let preset = engine.presetBanks[bank] ?? ShootingPreset.factoryDefault(for: bank)
                        let isSelected = engine.activePresetBank == bank
                        Button {
                            engine.recallPreset(bank)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(bank.rawValue) · \(preset.name)")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(isSelected ? accent : .white)
                                    Text(summaryText(for: preset))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if isSelected {
                                    Text("ACTIVE")
                                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(accent)
                                        .foregroundColor(.black)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                Section("Night & Astrophotography") {
                    Button {
                        engine.toggleAstroBlackout()
                        dismiss()
                    } label: {
                        HStack {
                            Label(
                                engine.astro.isBlackoutEnabled ? "Exit Astro Blackout Mode" : "Enable Astro Blackout Mode",
                                systemImage: "moon.stars.fill"
                            )
                            .foregroundColor(engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .white)
                            Spacer()
                            if engine.astro.isBlackoutEnabled {
                                Text("ON")
                                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                    .foregroundColor(.vulpesAstroRed)
                            }
                        }
                    }
                }

                Section("Save Current State to Bank") {
                    ForEach(PresetBankID.allCases) { bank in
                        Button {
                            engine.saveCurrentToPreset(bank)
                            dismiss()
                        } label: {
                            Label("Save Current Settings to \(bank.rawValue)", systemImage: "square.and.arrow.down")
                        }
                    }
                }

                Section("Reset Factory Defaults") {
                    ForEach(PresetBankID.allCases) { bank in
                        Button(role: .destructive) {
                            engine.resetPresetToDefault(bank)
                        } label: {
                            Text("Reset \(bank.rawValue) (\(bank.defaultTitle))")
                        }
                    }
                }
            }
            .navigationTitle("Custom Banks & Astro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundColor(accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func summaryText(for preset: ShootingPreset) -> String {
        if preset.captureMode == .video {
            return "\(preset.videoFrameRate.label)fps · \(preset.monitoring.colorProfile.rawValue) · \(preset.monitoring.activeLUTName ?? "No LUT")"
        }
        return "\(preset.photoFormatKind.rawValue) \(preset.photoResolution.label) · \(preset.exposure.shutterSpeed.compactFractionString)"
    }
}
