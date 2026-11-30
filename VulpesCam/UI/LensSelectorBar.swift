import SwiftUI

struct LensSelectorBar: View {
    let selectedLens: LensOption
    let displayZoomFactor: CGFloat
    let macroMode: MacroMode
    let onSelectLens: (LensOption) -> Void
    let onSelectMacroMode: (MacroMode) -> Void

    @State private var isZoomExpanded = false
    @State private var isMacroExpanded = false

    var body: some View {
        HStack(spacing: 10) {
            // Collapsible Zoom Level Selector
            if isZoomExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LensOption.allCases) { lens in
                            Button {
                                onSelectLens(lens)
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    isZoomExpanded = false
                                }
                            } label: {
                                VStack(spacing: 1) {
                                    Text(lens.rawValue)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    Text(lens.focalLengthLabel)
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .opacity(0.75)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(selectedLens == lens ? Color.orange : Color.black.opacity(0.65))
                                .foregroundColor(selectedLens == lens ? .black : .white)
                                .clipShape(Capsule())
                            }
                        }
                    }
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        isMacroExpanded = false
                        isZoomExpanded = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(formattedZoom)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.7)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.65))
                    .foregroundColor(.orange)
                    .clipShape(Capsule())
                }
                .accessibilityLabel("Zoom Level")
            }

            Spacer(minLength: 4)

            // Collapsible Macro Mode Selector (Auto / On / Off)
            if isMacroExpanded {
                HStack(spacing: 5) {
                    ForEach(MacroMode.allCases) { mode in
                        Button {
                            onSelectMacroMode(mode)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                isMacroExpanded = false
                            }
                        } label: {
                            Text(mode.rawValue.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(macroMode == mode ? Color.yellow : Color.black.opacity(0.65))
                                .foregroundColor(macroMode == mode ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        isZoomExpanded = false
                        isMacroExpanded = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.macro")
                            .font(.system(size: 11, weight: .semibold))
                        Text("MACRO: \(macroMode.rawValue.uppercased())")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(macroMode == .on ? Color.yellow : Color.black.opacity(0.65))
                    .foregroundColor(macroMode == .on ? .black : .white)
                    .clipShape(Capsule())
                }
                .accessibilityLabel("Macro Mode")
            }
        }
        .padding(.horizontal, 14)
    }

    private var formattedZoom: String {
        if abs(displayZoomFactor - displayZoomFactor.rounded()) < 0.05 {
            return String(format: "%.0fx", displayZoomFactor)
        }
        return String(format: "%.1fx", displayZoomFactor)
    }
}
