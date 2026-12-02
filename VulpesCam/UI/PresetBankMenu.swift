import SwiftUI

/// Top-bar rapid-recall menu for Custom Shooting Banks (C1 / C2 / C3) and Astro Blackout Mode.
struct PresetBankMenu: View {
    @ObservedObject var engine: CameraEngine
    var rotationAngle: Angle = .zero

    private var accent: Color {
        engine.astro.isBlackoutEnabled ? .vulpesAstroRed : .vulpesAmber
    }

    var body: some View {
        Menu {
            Section("Recall Bank") {
                ForEach(PresetBankID.allCases) { bank in
                    let preset = engine.presetBanks[bank] ?? ShootingPreset.factoryDefault(for: bank)
                    Button {
                        engine.recallPreset(bank)
                    } label: {
                        HStack {
                            Text("\(bank.rawValue) · \(preset.name)")
                            if engine.activePresetBank == bank {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Section("Save Current State") {
                ForEach(PresetBankID.allCases) { bank in
                    Button {
                        engine.saveCurrentToPreset(bank)
                    } label: {
                        Label("Save to \(bank.rawValue)", systemImage: "square.and.arrow.down")
                    }
                }
            }

            Section("Night & Astrophotography") {
                Button {
                    engine.toggleAstroBlackout()
                } label: {
                    Label(
                        engine.astro.isBlackoutEnabled ? "Exit Astro Blackout" : "Astro Blackout Mode",
                        systemImage: "moon.stars.fill"
                    )
                }
            }

            Section("Factory Defaults") {
                ForEach(PresetBankID.allCases) { bank in
                    Button(role: .destructive) {
                        engine.resetPresetToDefault(bank)
                    } label: {
                        Text("Reset \(bank.rawValue) (\(bank.defaultTitle))")
                    }
                }
            }
        } label: {
            let isActive = engine.activePresetBank != nil || engine.astro.isBlackoutEnabled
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
    }
}
