import SwiftUI
import TokenPulseCore

/// 1px hairline divider matching `shell/Ui/PanelSeparator.qml`.
struct PanelSeparator: View {
    let style: PulseStyle

    var body: some View {
        Rectangle()
            .fill(style.separator)
            .frame(height: 1)
    }
}

/// Uppercase dim section title matching `shell/Ui/PanelSectionHeader.qml`.
struct PanelSectionHeader: View {
    let text: String
    let style: PulseStyle

    var body: some View {
        Text(text.uppercased())
            .font(PulseStyle.fontCaptionBold)
            .tracking(1.1)
            .foregroundColor(style.heroDim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Square top-right hero icon button matching `ai-agents-panel.webp` (`HeroButton`).
struct PanelHeroButton: View {
    let systemName: String
    let tooltip: String
    let style: PulseStyle
    var isActive: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Rectangle()
                    .fill(isActive ? style.tileHoverFill : (isHovered ? style.hoverFill : style.heroButtonFill))
                    .overlay(
                        Rectangle()
                            .strokeBorder(
                                (isHovered || isActive) ? style.accent : Color.clear,
                                lineWidth: 1
                            )
                    )
                Image(systemName: systemName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor((isHovered || isActive) ? style.accent : style.foreground)
                    .rotationEffect(.degrees(isSpinning ? 360 : 0))
                    .animation(
                        isSpinning
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: isSpinning
                    )
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(tooltip)
    }
}

/// Inline 22x22 action button on provider header rows matching `PanelActionButton` (`outlined: true`).
struct PanelActionButton: View {
    let systemName: String
    let tooltip: String
    let style: PulseStyle
    var tint: Color? = nil
    var isHighlighted: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hot = isHovered || isHighlighted
        Button(action: action) {
            ZStack {
                Rectangle()
                    .fill(Color.clear)
                    .overlay(
                        Rectangle()
                            .strokeBorder(hot ? style.accent : Color.clear, lineWidth: 1)
                    )
                Image(systemName: systemName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(hot ? style.accent : (tint ?? style.foreground))
            }
            .frame(width: 23, height: 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(tooltip)
    }
}

/// Clickable strip shown above the agents when a newer release is available.
struct UpdateBanner: View {
    let text: String
    let actionTitle: String
    let style: PulseStyle
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.accent)
                Text(text)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(actionTitle)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.accent)
                    .underline(isHovered)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isHovered ? style.tileHoverFill : style.tileFill)
            .overlay(Rectangle().strokeBorder(style.accent, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Pill-rounded quota progress track, with 160ms animation,
/// urgent red alarm state at >= 90%, and optional vertical ticks for model-scoped allowances.
struct QuotaMeter: View {
    let value: Double
    let alarming: Bool
    let style: PulseStyle
    var markers: [ScopedLimitMarker] = []
    var thickness: CGFloat = PulseStyle.meterThickness

    var body: some View {
        let clamped = max(0.0, min(1.0, value))
        let fillColor = alarming ? style.urgent : style.foreground

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(style.track)
                    .frame(height: thickness)

                if clamped > 0 {
                    Capsule()
                        .fill(fillColor)
                        .frame(width: max(thickness, w * clamped), height: thickness)
                        .animation(.easeOut(duration: 0.16), value: clamped)
                }

                // Scoped model ticks ("Opus Weekly", "Claude/GPT Session")
                ForEach(markers) { marker in
                    let tickW: CGFloat = max(2, round(thickness * 0.5))
                    let tickH: CGFloat = thickness * 2.5
                    let xPos = max(0, min(w - tickW, w * max(0, min(1, marker.percent)) - tickW / 2))
                    Capsule()
                        .fill(marker.percent >= 0.9 ? style.urgent : style.foreground)
                        .frame(width: tickW, height: tickH)
                        .offset(x: xPos)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: max(thickness * 2.5, 10))
    }
}

/// Compact quota limit row:
/// `[Title 34%]  [Meter ...]  [20pt gap]  [Reset duration / inline % right-aligned]`
/// with styled hover detail popover showing exact % used, reset countdown, stale age & scoped limits.
struct CompactLimitRow: View {
    let window: DisplayLimitWindow
    let stale: Bool
    let fetchedAtMs: Double
    let alarmThreshold: Double
    let showInlinePercent: Bool
    let now: Date
    let style: PulseStyle
    let l10n: L10n

    @State private var isHovered = false

    private var alarming: Bool { window.percent >= alarmThreshold }

    private var rightText: String {
        if showInlinePercent {
            let pct = Int(round(window.percent * 100))
            if let rem = window.resetRemainingSeconds(at: now) {
                return "\(pct)% · \(PulseFormatting.formatDuration(seconds: rem, l10n: l10n))"
            }
            return "\(pct)%"
        }
        if let rem = window.resetRemainingSeconds(at: now) {
            return PulseFormatting.formatDuration(seconds: rem, l10n: l10n)
        }
        return "\(Int(round(window.percent * 100)))%"
    }

    private var tooltipLines: [String] {
        var lines: [String] = []
        let pct = Int(round(window.percent * 100))
        let remStr = window.resetRemainingSeconds(at: now).map { PulseFormatting.formatDuration(seconds: $0, l10n: l10n) }
        lines.append(l10n.windowUsed(title: window.title, percent: pct, resetsIn: remStr))
        if stale {
            if fetchedAtMs > 0 {
                let ageSec = now.timeIntervalSince1970 - fetchedAtMs / 1000.0
                if ageSec > 60 {
                    lines.append(l10n.lastUpdatedAgo(PulseFormatting.formatDuration(seconds: ageSec, l10n: l10n)))
                } else {
                    lines.append(l10n.lastUpdatedJustNow)
                }
            } else {
                lines.append(l10n.cachedEstimate)
            }
        }
        for s in window.scoped {
            let spct = Int(round(s.percent * 100))
            lines.append(l10n.scopedUsed(model: s.title, percent: spct, windowCanonical: window.title))
        }
        return lines
    }

    var body: some View {
        GeometryReader { geo in
            let labelW = geo.size.width * PulseStyle.labelColumnRatio
            let rightW: CGFloat = showInlinePercent ? 92 : PulseStyle.valueColumnWidth

            HStack(spacing: 0) {
                Text(l10n.windowTitle(window.title))
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: labelW, alignment: .leading)

                QuotaMeter(
                    value: window.percent,
                    alarming: alarming,
                    style: style,
                    markers: window.scoped
                )
                .padding(.trailing, 20)

                Text(rightText)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(alarming ? style.urgent : style.dim)
                    .lineLimit(1)
                    .frame(width: rightW, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 16)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .overlay(alignment: .top) {
            if isHovered {
                PanelTooltip(lines: tooltipLines, style: style)
                    .offset(y: -((CGFloat(tooltipLines.count) * 14) + 18))
                    .zIndex(50)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Baseline-anchored pill sparkline row for recent daily token activity.
struct TokenSparklineRow: View {
    let title: String
    let days: [DailyTokens]
    let totalTokens: Int
    let style: PulseStyle
    let l10n: L10n

    @State private var hoveredIndex: Int? = nil

    var body: some View {
        let maxCount = max(1, days.map(\.messageCount).max() ?? 0)

        GeometryReader { geo in
            let labelW = geo.size.width * PulseStyle.labelColumnRatio
            let rightW = PulseStyle.valueColumnWidth

            HStack(spacing: 0) {
                Text(title)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                    .lineLimit(1)
                    .frame(width: labelW, alignment: .leading)

                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                        let isHot = hoveredIndex == idx
                        let ratio = Double(day.messageCount) / Double(maxCount)
                        let barH: CGFloat = day.messageCount > 0 ? max(4, CGFloat(ratio) * 12.0) : 2.5
                        let barW: CGFloat = days.count <= 10 ? 5.0 : 3.5
                        ZStack(alignment: .bottom) {
                            Color.clear
                            Capsule()
                                .fill(isHot ? style.accent : (day.messageCount > 0 ? style.foreground : style.track))
                                .frame(width: barW, height: barH)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            hoveredIndex = hovering ? idx : (hoveredIndex == idx ? nil : hoveredIndex)
                        }
                    }
                }
                .frame(height: 13, alignment: .bottom)
                .padding(.trailing, 20)

                Text(PulseFormatting.formatTokenCount(totalTokens))
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.dim)
                    .lineLimit(1)
                    .frame(width: rightW, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 16)
        .overlay(alignment: .top) {
            if let idx = hoveredIndex, idx >= 0, idx < days.count {
                let d = days[idx]
                let label = PulseFormatting.shortDayLabel(forDateString: d.date, locale: l10n.locale)
                let countText = PulseFormatting.formatTokenCount(d.messageCount)
                PanelTooltip(
                    lines: [l10n.sparklineDayTooltip(dayLabel: label, tokens: countText)],
                    style: style
                )
                .offset(y: -30)
                .zIndex(50)
                .allowsHitTesting(false)
            }
        }
    }
}

/// Tooltip visual style: sharp corners, panel bg, 1px border, monospace text.
struct PanelTooltip: View {
    let lines: [String]
    let style: PulseStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.foreground)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(style.background)
        .overlay(
            Rectangle()
                .strokeBorder(style.tooltipBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 6, x: 0, y: 3)
    }
}

/// Bottom 2x2 quick action tile button.
struct QuickActionTile: View {
    let systemName: String
    let title: String
    let style: PulseStyle
    var isActive: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hot = isHovered || isActive
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(height: 16)
                    .foregroundColor(style.accent)
                Text(title)
                    .font(PulseStyle.fontBodyBold)
                    .foregroundColor(hot ? style.accent : style.foreground)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(hot ? style.tileHoverFill : style.tileFill)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
