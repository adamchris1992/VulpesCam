import SwiftUI

extension Color {
    /// Pure OLED black (#000000).
    static let vulpesBlack = Color(red: 0.0, green: 0.0, blue: 0.0)
    /// Signature amber/gold accent (#FFB800) reserved for active selections and key states.
    static let vulpesAmber = Color(red: 1.0, green: 0.7216, blue: 0.0)
    /// Deep red-light monochrome accent (#FF2A2A) for True Blackout / Astrophotography mode.
    static let vulpesAstroRed = Color(red: 1.0, green: 42.0 / 255.0, blue: 42.0 / 255.0)
    /// Translucent dark charcoal pill surface: rgba(20, 20, 22, 0.72).
    static let vulpesHUD = Color(red: 20.0 / 255.0, green: 20.0 / 255.0, blue: 22.0 / 255.0).opacity(0.72)
    /// Crisp subtle border: rgba(255, 255, 255, 0.14).
    static let vulpesBorder = Color.white.opacity(0.14)
    /// Subtle amber highlight border for active contextual containers.
    static let vulpesActiveBorder = Color(red: 1.0, green: 0.7216, blue: 0.0).opacity(0.45)
    /// Muted gray secondary typography.
    static let vulpesMuted = Color.white.opacity(0.62)
}

enum VulpesMetrics {
    static let pillHeight: CGFloat = 34
    static let minHitTarget: CGFloat = 44
    static let cornerRadius: CGFloat = 10
    static let horizontalMargin: CGFloat = 16
}

extension View {
    /// Rotates a HUD control in place to stay upright relative to gravity,
    /// adding optional vertical breathing room in landscape so rotated wide pills don't clip.
    func uprightInPlace(_ angle: Angle, landscapeVerticalPad: CGFloat = 0) -> some View {
        let isLandscape = abs(angle.degrees) == 90
        return self
            .rotationEffect(angle)
            .padding(.vertical, isLandscape ? landscapeVerticalPad : 0)
    }
}
