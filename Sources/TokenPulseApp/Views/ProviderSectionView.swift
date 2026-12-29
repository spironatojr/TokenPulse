import SwiftUI
import TokenPulseCore

/// Provider section displaying brand mark, plan tier, quota meters, and expandable token stats.
/// Renders:
/// - 1px hairline separator
/// - Header row: brand SVG mark + bold provider name + dim plan tier (hover shows email) + note icon + action buttons (`★`, `>_`)
/// - Limit rows (`Session`, `Weekly`) with exact 34% label / pill meter / reset countdown geometry
/// - Token sparkline (`Last 7 days`) when no limits are available or when expanded
/// - Expandable inline breakdown drawer showing today's tokens, prompts, sessions & model splits
struct ProviderSectionView: View {
    let record: UsageRecord
    let index: Int
    let totalCount: Int
    let isDefault: Bool
    let launchHotKeyLabel: String
    let isExpanded: Bool
    let isHighlighted: Bool
    let showInlinePercent: Bool
    let alarmThreshold: Double
    let now: Date
    let style: PulseStyle
    let l10n: L10n

    let onMakeDefault: () -> Void
    let onLaunchCLI: () -> Void
    let onSignIn: () -> Void
    let onEnableKeychain: () -> Void
    let onRemove: () -> Void
    let onToggleExpand: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    @State private var isSectionHovered = false
    @State private var isPlanHovered = false
    @State private var isNoteHovered = false
    @State private var isSignInHovered = false
    @State private var isRemoveHovered = false

    private var windows: [DisplayLimitWindow] {
        record.displayWindows(at: now)
    }

    private var hasUsageNote: Bool {
        guard !record.isSignedOut else { return false }
        let status = record.usageStatusText
        if status.isEmpty && !(record.limitsStale && !record.authHelpText.isEmpty) { return false }
        return !(record.authHelpText.isEmpty && status.isEmpty)
    }

    private var usageNoteMessage: String {
        l10n.providerNote(record.authHelpText.isEmpty ? record.usageStatusText : record.authHelpText)
    }

    private var showSparklineRow: Bool {
        windows.isEmpty && record.hasLocalStats && !record.recentDays.isEmpty
    }

    private var resetCreditsSummary: String? {
        guard let credits = record.resetCredits, credits.available > 0 else { return nil }
        let remStr: String? = {
            guard let exp = PulseFormatting.parseISO8601(credits.nextExpiresAt), exp > now else { return nil }
            return PulseFormatting.formatDuration(seconds: exp.timeIntervalSince(now), l10n: l10n)
        }()
        return l10n.freeResets(count: credits.available, expiresIn: remStr)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelSeparator(style: style)

            // Header row: Brand Mark · Provider Name · Plan · [Info] ... [Move/Details/Star/>_]
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    ProviderMarkView(providerId: record.id, theme: style.theme, size: 16)
                        .padding(3)
                        .background(isHighlighted ? style.hoverFill : Color.clear)
                        .overlay(
                            Rectangle()
                                .strokeBorder(isHighlighted ? style.accent : Color.clear, lineWidth: 1)
                        )
                        .padding(-3)

                    Text(record.name)
                        .font(PulseStyle.fontBodyBold)
                        .foregroundColor(style.foreground)
                        .lineLimit(1)
                        .padding(.leading, 10)

                    if !record.tierLabel.isEmpty {
                        Text(record.tierLabel)
                            .font(PulseStyle.fontCaption)
                            .foregroundColor(style.dim)
                            .lineLimit(1)
                            .padding(.leading, 8)
                            .onHover { isPlanHovered = $0 }
                            .overlay(alignment: .topLeading) {
                                if isPlanHovered && !record.accountName.isEmpty {
                                    PanelTooltip(lines: [record.accountName], style: style)
                                        .offset(y: -30)
                                        .zIndex(60)
                                        .allowsHitTesting(false)
                                }
                            }
                    }

                    if hasUsageNote {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                            .foregroundColor(style.dim)
                            .padding(.leading, 7)
                            .onHover { isNoteHovered = $0 }
                            .overlay(alignment: .topLeading) {
                                if isNoteHovered {
                                    PanelTooltip(lines: [usageNoteMessage], style: style)
                                        .frame(maxWidth: 280)
                                        .offset(y: -36)
                                        .zIndex(60)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onToggleExpand()
                }

                Spacer(minLength: 6)

                // Right-edge action buttons (matching Panel.qml sectionActions)
                HStack(spacing: 5) {
                    if isSectionHovered && totalCount > 1 {
                        if index > 0 {
                            PanelActionButton(
                                systemName: "chevron.up",
                                tooltip: l10n.tipMoveUp,
                                style: style,
                                action: onMoveUp
                            )
                        }
                        if index < totalCount - 1 {
                            PanelActionButton(
                                systemName: "chevron.down",
                                tooltip: l10n.tipMoveDown,
                                style: style,
                                action: onMoveDown
                            )
                        }
                    }

                    if isSectionHovered || isExpanded {
                        PanelActionButton(
                            systemName: isExpanded ? "chart.bar.fill" : "chart.bar",
                            tooltip: isExpanded ? l10n.tipHideBreakdown : l10n.tipShowBreakdown,
                            style: style,
                            tint: isExpanded ? style.accent : style.dim,
                            action: onToggleExpand
                        )
                    }

                    // Default star: filled accent at rest on default provider, outline on hover for others
                    if isDefault || isSectionHovered {
                        let starTip = l10n.tipDefaultStar(isDefault: isDefault, name: record.name, hotKey: launchHotKeyLabel)
                        PanelActionButton(
                            systemName: isDefault ? "star.fill" : "star",
                            tooltip: starTip,
                            style: style,
                            tint: isDefault ? style.accent : style.foreground,
                            action: onMakeDefault
                        )
                    }

                    // Terminal launch button (`>_`) always visible on right edge
                    PanelActionButton(
                        systemName: "terminal",
                        tooltip: l10n.tipOpenTerminal(record.name),
                        style: style,
                        action: onLaunchCLI
                    )
                }
            }
            .frame(height: 20)

            // Sign-in required link (exact match to Panel.qml TextLink in urgent color)
            if record.isSignedOut {
                Button(action: onSignIn) {
                    Text(l10n.signInRequired)
                        .font(PulseStyle.fontCaption)
                        .underline(isSignInHovered)
                        .foregroundColor(style.urgent)
                }
                .buttonStyle(.plain)
                .onHover { isSignInHovered = $0 }
                .help(record.authHelpText.isEmpty ? l10n.tipRunAuth(record.providerID?.loginCommand ?? "") : record.authHelpText)
            }

            // Limit windows: Session / Weekly meters
            if !windows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(windows) { win in
                        CompactLimitRow(
                            window: win,
                            stale: record.limitsStale,
                            fetchedAtMs: record.limitsFetchedAt,
                            alarmThreshold: alarmThreshold,
                            showInlinePercent: showInlinePercent,
                            now: now,
                            style: style,
                            l10n: l10n
                        )
                    }

                    if let creditsText = resetCreditsSummary {
                        Text(creditsText)
                            .font(PulseStyle.fontCaption)
                            .foregroundColor(style.dim)
                    }
                }
            }

            // When no active quota windows exist, show the 7-day pill sparkline (or status)
            if showSparklineRow {
                TokenSparklineRow(
                    title: l10n.last7Days,
                    days: record.recentDays,
                    totalTokens: record.weekTotalTokens,
                    style: style,
                    l10n: l10n
                )
            } else if windows.isEmpty && !record.isSignedOut {
                let statusLine = !record.usageStatusText.isEmpty
                    ? l10n.providerNote(record.usageStatusText)
                    : l10n.noUsageYet(command: record.providerID?.cliCommand ?? record.id)
                Text(statusLine)
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.dim)
                    .lineLimit(2)
            }

            // Inline expandable breakdown drawer (tokens today, 7d sparkline, per-model splits)
            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    if !windows.isEmpty && !record.recentDays.isEmpty {
                        TokenSparklineRow(
                            title: l10n.last7Days,
                            days: record.recentDays,
                            totalTokens: record.weekTotalTokens,
                            style: style,
                            l10n: l10n
                        )
                    }

                    Text(l10n.inlineFacts(
                        todayTokens: PulseFormatting.formatTokenCount(record.todayTotalTokens),
                        prompts: record.todayPrompts,
                        sessions: record.todaySessions,
                        activeDays: record.activeDays
                    ))
                        .font(PulseStyle.fontCaption)
                        .foregroundColor(style.dim)
                        .lineLimit(1)

                    if !record.modelUsage.isEmpty {
                        let sortedModels = record.modelUsage
                            .map { (id: $0.key, bucket: $0.value) }
                            .filter { $0.bucket.totalTokens > 0 }
                            .sorted { $0.bucket.totalTokens > $1.bucket.totalTokens }
                            .prefix(4)
                        let maxModelTokens = max(1, sortedModels.first?.bucket.totalTokens ?? 1)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(sortedModels), id: \.id) { item in
                                ModelMiniRow(
                                    modelId: item.id,
                                    bucket: item.bucket,
                                    maxTokens: maxModelTokens,
                                    style: style,
                                    l10n: l10n
                                )
                            }
                        }
                    }

                    Button(action: onRemove) {
                        Text(l10n.removeFromList)
                            .font(PulseStyle.fontCaption)
                            .underline(isRemoveHovered)
                            .foregroundColor(isRemoveHovered ? style.accent : style.dim)
                    }
                    .buttonStyle(.plain)
                    .onHover { isRemoveHovered = $0 }
                    .help(l10n.tipRemoveFromList)
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
        .onHover { hovering in
            isSectionHovered = hovering
        }
    }
}

private struct ModelMiniRow: View {
    let modelId: String
    let bucket: TokenBucket
    let maxTokens: Int
    let style: PulseStyle
    let l10n: L10n

    @State private var isHovered = false

    var body: some View {
        let ratio = Double(bucket.totalTokens) / Double(max(1, maxTokens))
        let name = PulseFormatting.friendlyModelName(modelId)

        GeometryReader { geo in
            let labelW = geo.size.width * 0.44
            HStack(spacing: 0) {
                Text(name)
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: labelW, alignment: .leading)

                QuotaMeter(
                    value: ratio,
                    alarming: false,
                    style: style,
                    thickness: 3
                )
                .padding(.trailing, 14)

                Text(PulseFormatting.formatTokenCount(bucket.totalTokens))
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.dim)
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 14)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .overlay(alignment: .top) {
            if isHovered {
                let split = l10n.tokenSplit(
                    input: PulseFormatting.formatTokenCount(bucket.inputTokens),
                    output: PulseFormatting.formatTokenCount(bucket.outputTokens),
                    cache: PulseFormatting.formatTokenCount(bucket.cacheReadInputTokens + bucket.cacheCreationInputTokens)
                )
                PanelTooltip(lines: [name, split], style: style)
                    .offset(y: -44)
                    .zIndex(60)
                    .allowsHitTesting(false)
            }
        }
    }
}
