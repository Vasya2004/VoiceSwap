import AppKit

/// Molvy brand colours, mirrored from the design system's tokens
/// (https://claude.ai/artifact/Rkpd1HR6CxudbG81kwMbLm). Light/dark pairs follow the window appearance.
enum MolvyBrand {
    /// Tech orange: fills only (selected states, record indicator, the capsule). Not for text on light grounds.
    static let accent = rgb(0xFF5A00)
    /// Light end of the capsule gradient; the "transcribing" state.
    static let accentCore = rgb(0xFFA46B)
    /// Pressed primary, chart peaks.
    static let accentDeep = rgb(0xC23A00)
    /// Orange for text and symbols on window/card backgrounds (≥4.9:1 in both themes).
    static let accentText = dynamic(light: 0xC23A00, dark: 0xFF8A4C)
    /// Background of the selected sidebar item and soft highlights.
    static let accentTint = dynamic(light: 0xFFF1E8, dark: 0x3A2418)

    static let success = dynamic(light: 0x15803D, dark: 0x4ADE80)
    static let warning = dynamic(light: 0xB45309, dark: 0xFBBF24)
    static let danger = dynamic(light: 0xDC2626, dark: 0xF87171)

    /// Always-dark ground of the recording HUD.
    static let hudSurface = rgb(0x1C1917)
    /// Status colours on the always-dark recording HUD (the dark-theme values).
    static let hudSuccess = rgb(0x4ADE80)
    static let hudWarning = rgb(0xFBBF24)

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        let lightColor = rgb(light), darkColor = rgb(dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        }
    }
}
