import SwiftUI

extension Color {
    /// Pure OLED black (#000000).
    static let vulpesBlack = Color(red: 0.0, green: 0.0, blue: 0.0)
    /// Signature amber/gold accent (#FFB800).
    static let vulpesAmber = Color(red: 1.0, green: 0.7216, blue: 0.0)
    /// Translucent OLED-black HUD surface.
    static let vulpesHUD = Color.black.opacity(0.74)
    /// Subtle amber hairline border.
    static let vulpesBorder = Color(red: 1.0, green: 0.7216, blue: 0.0).opacity(0.32)
}
