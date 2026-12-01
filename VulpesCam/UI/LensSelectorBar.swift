import SwiftUI

struct LensSelectorBar: View {
    let selectedLens: LensOption
    let displayZoomFactor: CGFloat
    let macroMode: MacroMode
    var rotationAngle: Angle = .zero
    let onSelectLens: (LensOption) -> Void
    let onSelectMacroMode: (MacroMode) -> Void

    @State private var isZoomExpanded = false
    @State private var isMacroExpanded = false

    private var isLandscape: Bool { abs(rotationAngle.degrees) == 90 }

    var body: some View {
        HStack(spacing: 8) {
            if isZoomExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LensOption.allCases) { lens in
                            let selected = selectedLens == lens
                            Button {
                                onSelectLens(lens)
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    isZoomExpanded = false
                                }
                            } label: {
                                Text(lens.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 10)
                                    .frame(height: VulpesMetrics.pillHeight)
                                    .background(selected ? Color.vulpesAmber : Color.vulpesHUD)
                                    .foregroundColor(selected ? .black : .white)
                                    .overlay(Capsule().stroke(selected ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                                    .clipShape(Capsule())
                                    .rotationEffect(rotationAngle)
                                    .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                            }
                        }
                    }
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        isMacroExpanded = false
                        isZoomExpanded = true
                    }
                } label: {
                    Text(formattedZoom)
                        .font(.system(size: 12, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 14)
                        .frame(height: VulpesMetrics.pillHeight)
                        .background(Color.vulpesHUD)
                        .foregroundColor(.vulpesAmber)
                        .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
                        .clipShape(Capsule())
                        .rotationEffect(rotationAngle)
                        .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }
                .accessibilityLabel("Zoom Level")
            }

            Spacer(minLength: 4)

            if isMacroExpanded {
                HStack(spacing: 6) {
                    ForEach(MacroMode.allCases) { mode in
                        let selected = macroMode == mode
                        Button {
                            onSelectMacroMode(mode)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                isMacroExpanded = false
                            }
                        } label: {
                            Text(mode.shortLabel)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .frame(height: VulpesMetrics.pillHeight)
                                .background(selected ? Color.vulpesAmber : Color.vulpesHUD)
                                .foregroundColor(selected ? .black : .white)
                                .overlay(Capsule().stroke(selected ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                                .clipShape(Capsule())
                                .rotationEffect(rotationAngle)
                                .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                        }
                    }
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        isZoomExpanded = false
                        isMacroExpanded = true
                    }
                } label: {
                    let isOn = macroMode == .on
                    HStack(spacing: 4) {
                        Image(systemName: "camera.macro")
                            .font(.system(size: 11, weight: .semibold))
                        Text(macroMode.shortLabel)
                            .font(.system(size: 11, weight: .bold))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: VulpesMetrics.pillHeight)
                    .background(isOn ? Color.vulpesAmber : Color.vulpesHUD)
                    .foregroundColor(isOn ? .black : .white)
                    .overlay(Capsule().stroke(isOn ? Color.vulpesAmber : Color.vulpesBorder, lineWidth: 1))
                    .clipShape(Capsule())
                    .rotationEffect(rotationAngle)
                    .frame(minWidth: VulpesMetrics.minHitTarget, minHeight: VulpesMetrics.minHitTarget)
                }
                .accessibilityLabel("Macro Mode")
            }
        }
        .padding(.vertical, isLandscape ? 8 : 0)
        .padding(.horizontal, VulpesMetrics.horizontalMargin)
    }

    private var formattedZoom: String {
        if abs(displayZoomFactor - displayZoomFactor.rounded()) < 0.05 {
            return String(format: "%.0fx", displayZoomFactor)
        }
        return String(format: "%.1fx", displayZoomFactor)
    }
}
