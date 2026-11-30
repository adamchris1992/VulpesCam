import SwiftUI

struct LensSelectorBar: View {
    let selectedLens: LensOption
    let macroLockEnabled: Bool
    let onSelectLens: (LensOption) -> Void
    let onToggleMacroLock: (Bool) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LensOption.allCases) { lens in
                        Button {
                            onSelectLens(lens)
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
                            .background(selectedLens == lens ? Color.orange : Color.black.opacity(0.55))
                            .foregroundColor(selectedLens == lens ? .black : .white)
                            .clipShape(Capsule())
                        }
                    }
                }
            }

            Button {
                onToggleMacroLock(!macroLockEnabled)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: macroLockEnabled ? "lock.fill" : "camera.macro")
                        .font(.system(size: 11, weight: .semibold))
                    Text("MACRO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(macroLockEnabled ? Color.yellow.opacity(0.9) : Color.black.opacity(0.55))
                .foregroundColor(macroLockEnabled ? .black : .white)
                .clipShape(Capsule())
            }
            .accessibilityLabel("Macro Lock")
        }
        .padding(.horizontal, 12)
    }
}
