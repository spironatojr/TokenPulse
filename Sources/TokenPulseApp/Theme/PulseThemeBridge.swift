import SwiftUI
import AppKit
import TokenPulseCore

extension TokenPulseCore.RGBColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
    }
}

/// SwiftUI styling tokens for TokenPulse
/// and `shell/plugins/agents/Panel.qml`.
struct PulseStyle {
    let theme: PulseTheme

    // Foundational colors
    var background: Color { theme.background.swiftUIColor }
    var foreground: Color { theme.foreground.swiftUIColor }
    var accent: Color { theme.accent.swiftUIColor }
    var urgent: Color { theme.urgent.swiftUIColor }
    var warning: Color { theme.warning.swiftUIColor }
    var green: Color { theme.green.swiftUIColor }

    // Panel.qml derived surface tokens
    var dim: Color { theme.dim.swiftUIColor }
    var heroDim: Color { theme.heroDim.swiftUIColor }
    var track: Color { foreground.opacity(0.18) }          // Style.selectedFillAlpha = 0.18
    var separator: Color { foreground.opacity(0.12) }      // PanelSeparator strength = 0.12
    var normalFill: Color { foreground.opacity(0.04) }     // Style.normalFillAlpha = 0.04
    var tileFill: Color { foreground.opacity(0.05) }       // StarterTile idle = 0.05
    var heroButtonFill: Color { foreground.opacity(0.06) } // HeroButton idle = 0.06
    var hoverFill: Color { foreground.opacity(0.08) }      // Style.hoverFillAlpha = 0.08
    var tileHoverFill: Color { accent.opacity(0.14) }      // StarterTile hot = 0.14
    var normalBorder: Color { foreground.opacity(0.40) }   // Style.normalBorderAlpha = 0.40
    var hoverBorder: Color { accent.opacity(0.85) }
    var tooltipBorder: Color { foreground.opacity(0.65) }

    // Panel geometry tokens (baseSize = 12)
    static let panelWidth: CGFloat = 380
    static let panelPadding: CGFloat = 18
    static let panelGap: CGFloat = 16
    static let cornerRadius: CGFloat = 0
    static let borderWidth: CGFloat = 2
    static let labelColumnRatio: CGFloat = 0.34
    static let valueColumnWidth: CGFloat = 56
    static let meterThickness: CGFloat = 4

    // Resolve installed monospace font (prefers JetBrainsMono Nerd Font Mono when installed)
    static let resolvedFontName: String? = {
        let candidates = [
            "JetBrainsMonoNFM-Regular",
            "JetBrainsMono Nerd Font Mono",
            "JetBrainsMonoNL-Regular",
            "JetBrains Mono",
            "SFMono-Regular",
            "Menlo-Regular"
        ]
        for name in candidates {
            if NSFont(name: name, size: 12) != nil {
                return name
            }
        }
        return nil
    }()

    static let resolvedBoldFontName: String? = {
        let candidates = [
            "JetBrainsMonoNFM-Bold",
            "JetBrainsMono Nerd Font Mono Bold",
            "JetBrainsMonoNL-Bold",
            "JetBrains Mono Bold",
            "SFMono-Bold",
            "Menlo-Bold"
        ]
        for name in candidates {
            if NSFont(name: name, size: 12) != nil {
                return name
            }
        }
        return nil
    }()

    static func font(size: CGFloat, bold: Bool = false) -> Font {
        if bold, let name = resolvedBoldFontName {
            return .custom(name, size: size)
        }
        if !bold, let name = resolvedFontName {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: bold ? .bold : .regular, design: .monospaced)
    }

    // Exact Style.qml font scale
    static var fontCaption: Font { font(size: 10) }
    static var fontCaptionBold: Font { font(size: 10, bold: true) }
    static var fontBodySmall: Font { font(size: 11) }
    static var fontBodySmallBold: Font { font(size: 11, bold: true) }
    static var fontBody: Font { font(size: 12) }
    static var fontBodyBold: Font { font(size: 12, bold: true) }
    static var fontTitleBold: Font { font(size: 14, bold: true) }
    static var fontHeading: Font { font(size: 16) }
    static var fontDisplay: Font { font(size: 24) }
}
