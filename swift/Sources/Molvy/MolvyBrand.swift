import MolvyCore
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

    // Warm neutrals of the control panel (design system: surface-0/1/2, hairline, ink…).
    static let surface0 = dynamic(light: 0xF6F5F4, dark: 0x161413)
    static let surface1 = dynamic(light: 0xFFFFFF, dark: 0x201D1B)
    static let surface2 = dynamic(light: 0xEFECEA, dark: 0x2A2624)
    static let sidebar = dynamic(light: 0xEFEDEB, dark: 0x1B1817)
    static let hairline = dynamic(light: 0xE3DFDC, dark: 0x36312E)
    static let ink = dynamic(light: 0x1A1614, dark: 0xF4F1EE)
    static let inkMuted = dynamic(light: 0x6B635E, dark: 0xA39A94)
    static let inkFaint = dynamic(light: 0x7E7570, dark: 0x948B85)
    static let warningTint = dynamic(light: 0xFDF3E4, dark: 0x33281A)
    static let scrim = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0, alpha: 0.5) : NSColor(srgbRed: 26 / 255, green: 22 / 255, blue: 20 / 255, alpha: 0.26)
    }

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
