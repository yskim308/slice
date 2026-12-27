import SwiftUI
import SliceCore

extension Color {
    init(hex: String) {
        let rgba = RGBAColor(hex: hex) ?? RGBAColor(red: 0.8, green: 0.83, blue: 0.88)
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }

    /// Adaptive cell background: crisp pastel in Light Mode, softly tinted card surface in Dark Mode.
    static func sliceFill(hex: String, colorScheme: ColorScheme) -> Color {
        let base = Color(hex: hex)
        if colorScheme == .dark {
            return base.opacity(0.28)
        } else {
            return base.opacity(0.92)
        }
    }

    /// Full-saturation crisp accent stripe color (slightly deepened in Light Mode for contrast).
    static func sliceAccent(hex: String, colorScheme: ColorScheme) -> Color {
        let rgba = RGBAColor(hex: hex) ?? RGBAColor(red: 0.5, green: 0.6, blue: 0.7)
        if colorScheme == .dark {
            return Color(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: 0.95)
        } else {
            let darkened = rgba.darkened(by: 0.28)
            return Color(.sRGB, red: darkened.red, green: darkened.green, blue: darkened.blue, opacity: 1.0)
        }
    }

    /// Readable foreground ink color inside a colored cell.
    static func sliceInk(hex: String, colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Color.white.opacity(0.94)
        } else {
            let rgba = RGBAColor(hex: hex) ?? RGBAColor(red: 0.8, green: 0.83, blue: 0.88)
            return rgba.relativeLuminance > 0.35 ? Color.black.opacity(0.84) : Color.white.opacity(0.96)
        }
    }
}
