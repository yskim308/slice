import Foundation

public struct RGBAColor: Sendable, Hashable, Codable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
        self.alpha = min(1, max(0, alpha))
    }

    public init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            self.init(red: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = Double((value & 0xFF000000) >> 24) / 255.0
            let g = Double((value & 0x00FF0000) >> 16) / 255.0
            let b = Double((value & 0x0000FF00) >> 8) / 255.0
            let a = Double(value & 0x000000FF) / 255.0
            self.init(red: r, green: g, blue: b, alpha: a)
        }
    }

    public var hexString: String {
        let r = Int((red * 255.0).rounded())
        let g = Int((green * 255.0).rounded())
        let b = Int((blue * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Relative luminance (WCAG) for contrast checks.
    public var relativeLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// Darkens the color by a factor (0 = black, 1 = unchanged), useful for crisp accent stripes.
    public func darkened(by factor: Double) -> RGBAColor {
        let f = max(0, min(1, 1.0 - factor))
        return RGBAColor(red: red * f, green: green * f, blue: blue * f, alpha: alpha)
    }

    /// Curated pastel palette starting with the user's exact Google Sheets category colors.
    public static let pastelPresets: [String] = [
        "#BBF7D0", // Good (Mint Green)
        "#FECACA", // Bad (Soft Coral Red)
        "#BFDBFE", // Neutral (Sky Blue)
        "#FFE599", // Social (Warm Yellow)
        "#E9D5FF", // Lavender
        "#FED7AA", // Peach
        "#A7F3D0", // Seafoam
        "#FBCFE8", // Rose
        "#CBD5E1", // Slate
        "#99F6E4"  // Aqua
    ]
}
