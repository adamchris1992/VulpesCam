import SwiftUI

/// Prominent Photo / Video mode toggle.
struct CaptureFormatBar: View {
    let selectedMode: CaptureMode
    let onSelectMode: (CaptureMode) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CaptureMode.allCases) { mode in
                Button {
                    onSelectMode(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 9)
                        .background(selectedMode == mode ? Color.vulpesAmber : Color.clear)
                        .foregroundColor(selectedMode == mode ? .black : .white.opacity(0.8))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(4)
        .background(Color.vulpesHUD)
        .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(Capsule())
    }
}
