import Foundation

public struct RGBColor: Equatable, Codable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            self.r = Double((value >> 16) & 0xFF) / 255.0
            self.g = Double((value >> 8) & 0xFF) / 255.0
            self.b = Double(value & 0xFF) / 255.0
        } else {
            self.r = 0.66
            self.g = 0.69
            self.b = 0.84
        }
    }

    /// Relative luminance (ITU-R BT.709).
    public var luminance: Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    public var isLight: Bool {
        luminance >= 0.5
    }

    /// Mirrors Qt.darker(color, factor): divides HSV value by `factor`.
    public func darker(by factor: Double) -> RGBColor {
        guard factor > 0 else { return self }
        return RGBColor(
            r: max(0, min(1, r / factor)),
            g: max(0, min(1, g / factor)),
            b: max(0, min(1, b / factor))
        )
    }

    /// For light themes where darker text would increase contrast instead of dimming,
    /// blend slightly toward background for readable dim text on light themes.
    public func dimmed(toward background: RGBColor, darkFactor: Double) -> RGBColor {
        if background.isLight {
            let t = 0.42
            return RGBColor(
                r: r + (background.r - r) * t,
                g: g + (background.g - g) * t,
                b: b + (background.b - b) * t
            )
        }
        return darker(by: darkFactor)
    }
}

public struct PulseTheme: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let isLight: Bool
    public let backgroundHex: String
    public let foregroundHex: String
    public let accentHex: String
    public let urgentHex: String
    public let warningHex: String
    public let mutedHex: String
    public let greenHex: String

    public var background: RGBColor { RGBColor(hex: backgroundHex) }
    public var foreground: RGBColor { RGBColor(hex: foregroundHex) }
    public var accent: RGBColor { RGBColor(hex: accentHex) }
    public var urgent: RGBColor { RGBColor(hex: urgentHex) }
    public var warning: RGBColor { RGBColor(hex: warningHex) }
    public var muted: RGBColor { RGBColor(hex: mutedHex) }
    public var green: RGBColor { RGBColor(hex: greenHex) }

    /// Mirrors Panel.qml `dim: Qt.darker(foreground, 1.55)`
    public var dim: RGBColor { foreground.dimmed(toward: background, darkFactor: 1.55) }
    /// Mirrors PanelHero.qml `dim: Qt.darker(foreground, 1.4)`
    public var heroDim: RGBColor { foreground.dimmed(toward: background, darkFactor: 1.4) }

    /// Built-in color themes for TokenPulse.
    public static let allThemes: [PulseTheme] = [
        PulseTheme(
            id: "tokyo-night",
            name: "Tokyo Night",
            isLight: false,
            backgroundHex: "#1a1b26",
            foregroundHex: "#a9b1d6",
            accentHex: "#7aa2f7",
            urgentHex: "#f7768e",
            warningHex: "#e0af68",
            mutedHex: "#414868",
            greenHex: "#9ece6a"
        ),
        PulseTheme(
            id: "catppuccin",
            name: "Catppuccin",
            isLight: false,
            backgroundHex: "#1e1e2e",
            foregroundHex: "#cdd6f4",
            accentHex: "#89b4fa",
            urgentHex: "#f38ba8",
            warningHex: "#f9e2af",
            mutedHex: "#585b70",
            greenHex: "#a6e3a1"
        ),
        PulseTheme(
            id: "ristretto",
            name: "Ristretto",
            isLight: false,
            backgroundHex: "#2c2525",
            foregroundHex: "#e6d9db",
            accentHex: "#f38d70",
            urgentHex: "#fd6883",
            warningHex: "#f9cc6c",
            mutedHex: "#72696a",
            greenHex: "#adda78"
        ),
        PulseTheme(
            id: "gruvbox",
            name: "Gruvbox",
            isLight: false,
            backgroundHex: "#282828",
            foregroundHex: "#d4be98",
            accentHex: "#7daea3",
            urgentHex: "#ea6962",
            warningHex: "#d8a657",
            mutedHex: "#665c54",
            greenHex: "#a9b665"
        ),
        PulseTheme(
            id: "nord",
            name: "Nord",
            isLight: false,
            backgroundHex: "#2e3440",
            foregroundHex: "#d8dee9",
            accentHex: "#81a1c1",
            urgentHex: "#bf616a",
            warningHex: "#ebcb8b",
            mutedHex: "#4c566a",
            greenHex: "#a3be8c"
        ),
        PulseTheme(
            id: "everforest",
            name: "Everforest",
            isLight: false,
            backgroundHex: "#2d353b",
            foregroundHex: "#d3c6aa",
            accentHex: "#7fbbb3",
            urgentHex: "#e67e80",
            warningHex: "#dbbc7f",
            mutedHex: "#475258",
            greenHex: "#a7c080"
        ),
        PulseTheme(
            id: "kanagawa",
            name: "Kanagawa",
            isLight: false,
            backgroundHex: "#1f1f28",
            foregroundHex: "#dcd7ba",
            accentHex: "#7e9cd8",
            urgentHex: "#c34043",
            warningHex: "#c0a36e",
            mutedHex: "#54546d",
            greenHex: "#76946a"
        ),
        PulseTheme(
            id: "matte-black",
            name: "Matte Black",
            isLight: false,
            backgroundHex: "#121212",
            foregroundHex: "#bebebe",
            accentHex: "#e68e0d",
            urgentHex: "#d35f5f",
            warningHex: "#f59e0b",
            mutedHex: "#333333",
            greenHex: "#ffc107"
        ),
        PulseTheme(
            id: "catppuccin-latte",
            name: "Catppuccin Latte",
            isLight: true,
            backgroundHex: "#eff1f5",
            foregroundHex: "#4c4f69",
            accentHex: "#1e66f5",
            urgentHex: "#d20f39",
            warningHex: "#df8e1d",
            mutedHex: "#acb0be",
            greenHex: "#40a02b"
        ),
        PulseTheme(
            id: "rose-pine",
            name: "Rosé Pine Dawn",
            isLight: true,
            backgroundHex: "#faf4ed",
            foregroundHex: "#575279",
            accentHex: "#56949f",
            urgentHex: "#b4637a",
            warningHex: "#ea9d34",
            mutedHex: "#cecacd",
            greenHex: "#286983"
        ),
        PulseTheme(
            id: "flexoki-light",
            name: "Flexoki Light",
            isLight: true,
            backgroundHex: "#fffcf0",
            foregroundHex: "#100f0f",
            accentHex: "#205ea6",
            urgentHex: "#d14d41",
            warningHex: "#d0a215",
            mutedHex: "#b7b5ac",
            greenHex: "#879a39"
        )
    ]

    public static var `default`: PulseTheme { allThemes[0] }

    public static func theme(id: String) -> PulseTheme {
        allThemes.first(where: { $0.id == id }) ?? .default
    }
}
