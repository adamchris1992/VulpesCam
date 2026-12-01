import SwiftUI

/// Centered pill-shaped Photo / Video mode switcher.
struct CaptureFormatBar: View {
    let selectedMode: CaptureMode
    let onSelectMode: (CaptureMode) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { mode in
                let isSelected = selectedMode == mode
                Button {
                    onSelectMode(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 20)
                        .frame(height: 32)
                        .background(isSelected ? Color.vulpesAmber : Color.clear)
                        .foregroundColor(isSelected ? .black : .vulpesMuted)
                        .clipShape(Capsule())
                        .frame(minHeight: VulpesMetrics.minHitTarget)
                }
            }
        }
        .padding(.horizontal, 4)
        .background(Color.vulpesHUD)
        .overlay(Capsule().stroke(Color.vulpesBorder, lineWidth: 1))
        .clipShape(Capsule())
    }
}
