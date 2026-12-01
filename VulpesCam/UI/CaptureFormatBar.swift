import SwiftUI

/// Centered pill-shaped Photo / Video mode switcher.
/// Rotates each mode label in place when the device is held horizontally
/// so the capsule never collides with the shutter button or lens bar.
struct CaptureFormatBar: View {
    let selectedMode: CaptureMode
    var rotationAngle: Angle = .zero
    let onSelectMode: (CaptureMode) -> Void

    private var isLandscape: Bool { abs(rotationAngle.degrees) == 90 }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { mode in
                let isSelected = selectedMode == mode
                Button {
                    onSelectMode(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: isLandscape ? 10 : 12, weight: .bold))
                        .rotationEffect(rotationAngle)
                        .frame(width: isLandscape ? 52 : nil, height: isLandscape ? 46 : 32)
                        .padding(.horizontal, isLandscape ? 0 : 20)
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
