import SwiftUI

// System materials (glass, sheet backgrounds, list cells) come from iOS itself and are not set here.
enum Theme {
    // Measured on the user's iPhone from the original app's screenshots, 2026-12-09.
    // iPhone screenshots are Display P3, so these values are P3 (see Color(hex:)).
    // Reading them as sRGB made every color paler than the original.
    /// The user's choice (2026-12-10): the measured #60D26D looked pale and yellowish on the phone,
    /// so green is deeper with a hint of blue; made a little darker again on 2026-12-10. Display P3.
    static let green = Color(hex: 0x3DC872)
    static let orange = Color(hex: 0xF09748)
    /// Light mode: a deeper yellow, because #F8D748 text is hard to read on white (2026-12-10).
    static let yellow = Color(dark: 0xF8D748, light: 0xE0AE00)
    static let red = Color(hex: 0xEB4B62)
    static let blue = Color(hex: 0x3F8EF7)
    static let cyan = Color(hex: 0x5FCFDD)
    static let purple = Color(hex: 0xC943EA)
    static let secondary = Color(dark: 0x98989E, light: 0x8A8A8E)
    static let tertiary = Color(dark: 0x606064, light: 0xC5C5C7)
    /// Green of the "New Session" and save pills in the original (lighter than the text green).
    static let pillGreen = Color(hex: 0x3DC872)
}

extension Color {
    /// A color measured from an iPhone screenshot (Display P3 values).
    init(hex: UInt32) {
        self.init(.displayP3,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// A color copied from the web app's CSS (sRGB values).
    init(web hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// `dark` is the measured dark-mode value (unchanged); `light` is its light-mode counterpart. Display P3.
    init(dark: UInt32, light: UInt32) {
        func p3(_ hex: UInt32) -> UIColor {
            UIColor(displayP3Red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? p3(dark) : p3(light) })
    }

    /// White at `opacity` in dark mode, black at the same opacity in light mode (faint fills and strokes).
    static func ink(_ opacity: Double) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: opacity) : UIColor(white: 0, alpha: opacity) })
    }

    /// Text and icons that are white in dark mode and black in light mode.
    /// Named inkText (not ink) so it cannot clash with the ink(_:) function above.
    static let inkText = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .black })
}

extension Color {
    /// Neutral gray: `darkWhite` in dark mode (the measured value, unchanged), `lightWhite` in light mode.
    init(darkWhite: CGFloat, lightWhite: CGFloat) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: darkWhite, alpha: 1) : UIColor(white: lightWhite, alpha: 1) })
    }
}

extension Color {
    /// Like init(dark:light:) but sRGB, for colors copied from the web app's CSS (the dark value is unchanged).
    init(webDark: UInt32, light: UInt32) {
        func srgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? srgb(webDark) : srgb(light) })
    }
}
