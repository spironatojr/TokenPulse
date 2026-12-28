import SwiftUI
import AppKit
import TokenPulseCore

// MARK: - Token Breakdown Subview ("Tokens by Day" & "Tokens by Model")

struct TokenBreakdownView: View {
    @ObservedObject var viewModel: AgentsViewModel
    let style: PulseStyle

    private var filteredRecords: [UsageRecord] {
        guard let selected = viewModel.selectedBreakdownProviderId else {
            return viewModel.records
        }
        return viewModel.records.filter { $0.id == selected }
    }

    private var aggregatedDays: [DailyTokens] {
        let dates = PulseFormatting.recentLocalDateStrings(days: 7, referenceDate: viewModel.now)
        var byDate: [String: Int] = Dictionary(uniqueKeysWithValues: dates.map { ($0, 0) })
        for rec in filteredRecords {
            for d in rec.recentDays where byDate[d.date] != nil {
                byDate[d.date, default: 0] += d.messageCount
            }
        }
        return dates.map { DailyTokens(date: $0, messageCount: byDate[$0] ?? 0) }
    }

    private var aggregatedModels: [(name: String, bucket: TokenBucket)] {
        var combined: [String: TokenBucket] = [:]
        for rec in filteredRecords {
            for (modelId, bucket) in rec.modelUsage {
                let friendly = PulseFormatting.friendlyModelName(modelId)
                var cur = combined[friendly] ?? TokenBucket()
                cur.add(bucket)
                combined[friendly] = cur
            }
        }
        return combined
            .map { (name: $0.key, bucket: $0.value) }
            .filter { $0.bucket.totalTokens > 0 }
            .sorted { $0.bucket.totalTokens > $1.bucket.totalTokens }
    }

    var body: some View {
        let l10n = viewModel.l10n
        let todayKey = PulseFormatting.localDateString(viewModel.now)
        let days = aggregatedDays
        let maxDay = max(1, days.map(\.messageCount).max() ?? 0)
        let models = aggregatedModels
        let maxModel = max(1, models.first?.bucket.totalTokens ?? 0)

        let totalToday = filteredRecords.reduce(0) { $0 + $1.todayTotalTokens }
        let totalPrompts = filteredRecords.reduce(0) { $0 + $1.todayPrompts }
        let totalSessions = filteredRecords.reduce(0) { $0 + $1.todaySessions }
        let totalAllTime = filteredRecords.reduce(0) { $0 + $1.totalTokensAllTime }

        VStack(alignment: .leading, spacing: 14) {
            PanelSeparator(style: style)

            // Provider filter chips
            HStack(spacing: 6) {
                FilterChip(
                    title: l10n.filterAll,
                    isSelected: viewModel.selectedBreakdownProviderId == nil,
                    style: style
                ) {
                    viewModel.selectedBreakdownProviderId = nil
                }

                ForEach(viewModel.records) { rec in
                    FilterChip(
                        title: rec.name,
                        providerId: rec.id,
                        isSelected: viewModel.selectedBreakdownProviderId == rec.id,
                        style: style
                    ) {
                        viewModel.selectedBreakdownProviderId = rec.id
                    }
                }
            }

            // Summary strip
            HStack(spacing: 0) {
                StatCell(label: l10n.statToday, value: PulseFormatting.formatTokenCount(totalToday), style: style)
                StatCell(label: l10n.statPrompts, value: "\(totalPrompts)", style: style)
                StatCell(label: l10n.statSessions, value: "\(totalSessions)", style: style)
                StatCell(label: l10n.statAllTime, value: PulseFormatting.formatTokenCount(totalAllTime), style: style)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(style.tileFill)

            PanelSeparator(style: style)

            // Tokens by day (7-day rolling rows, highlighting today!)
            PanelSectionHeader(text: l10n.tokensByDay, style: style)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(days.reversed()) { day in
                    let isToday = day.date == todayKey
                    let ratio = Double(day.messageCount) / Double(maxDay)
                    HStack(spacing: 0) {
                        Text(isToday ? l10n.todayLabel : PulseFormatting.shortDayLabel(forDateString: day.date, locale: l10n.locale))
                            .font(isToday ? PulseStyle.fontBodySmallBold : PulseStyle.fontBodySmall)
                            .foregroundColor(isToday ? style.accent : style.foreground)
                            .frame(width: 72, alignment: .leading)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(style.track)
                                    .frame(height: 4)
                                if day.messageCount > 0 {
                                    Capsule()
                                        .fill(isToday ? style.accent : style.foreground)
                                        .frame(width: max(4, geo.size.width * ratio), height: 4)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        }
                        .frame(height: 12)
                        .padding(.trailing, 14)

                        Text(PulseFormatting.formatTokenCount(day.messageCount))
                            .font(PulseStyle.fontBodySmall)
                            .foregroundColor(isToday ? style.accent : style.dim)
                            .frame(width: 54, alignment: .trailing)
                    }
                }
            }

            PanelSeparator(style: style)

            // Tokens by model (scaled relative to heaviest model, showing In/Out/Cache)
            PanelSectionHeader(text: l10n.tokensByModel, style: style)

            if models.isEmpty {
                Text(l10n.noModelLogsYet)
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.dim)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(models.prefix(8)), id: \.name) { item in
                        BreakdownModelRow(
                            name: item.name,
                            bucket: item.bucket,
                            maxTokens: maxModel,
                            style: style,
                            l10n: l10n
                        )
                    }
                }
            }
        }
    }
}

private struct FilterChip: View {
    let title: String
    var providerId: String? = nil
    let isSelected: Bool
    let style: PulseStyle
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let providerId {
                    ProviderMarkView(providerId: providerId, theme: style.theme, size: 11)
                }
                Text(title)
                    .font(isSelected ? PulseStyle.fontCaptionBold : PulseStyle.fontCaption)
                    .foregroundColor(isSelected ? style.accent : (isHovered ? style.foreground : style.dim))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isSelected ? style.tileHoverFill : (isHovered ? style.hoverFill : style.tileFill))
            .overlay(
                Rectangle()
                    .strokeBorder(isSelected ? style.accent : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct StatCell: View {
    let label: String
    let value: String
    let style: PulseStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(PulseStyle.font(size: 9, bold: true))
                .tracking(0.8)
                .foregroundColor(style.dim)
            Text(value)
                .font(PulseStyle.fontBodyBold)
                .foregroundColor(style.foreground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BreakdownModelRow: View {
    let name: String
    let bucket: TokenBucket
    let maxTokens: Int
    let style: PulseStyle
    let l10n: L10n

    var body: some View {
        let ratio = Double(bucket.totalTokens) / Double(max(1, maxTokens))
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                    .font(PulseStyle.fontBodySmallBold)
                    .foregroundColor(style.foreground)
                    .lineLimit(1)
                Spacer()
                Text(PulseFormatting.formatTokenCount(bucket.totalTokens))
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.dim)
            }

            QuotaMeter(value: ratio, alarming: false, style: style, thickness: 4)

            let cacheTotal = bucket.cacheReadInputTokens + bucket.cacheCreationInputTokens
            Text(l10n.tokenSplit(
                input: PulseFormatting.formatTokenCount(bucket.inputTokens),
                output: PulseFormatting.formatTokenCount(bucket.outputTokens),
                cache: PulseFormatting.formatTokenCount(cacheTotal)
            ))
                .font(PulseStyle.font(size: 9))
                .foregroundColor(style.dim)
        }
    }
}

// MARK: - Theme Picker Subview

struct ThemePickerView: View {
    @ObservedObject var viewModel: AgentsViewModel
    let style: PulseStyle

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelSeparator(style: style)
            PanelSectionHeader(text: viewModel.l10n.themesSectionHeader, style: style)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PulseTheme.allThemes) { candidate in
                    ThemeCard(
                        candidate: candidate,
                        isSelected: candidate.id == viewModel.settings.themeId,
                        style: style
                    ) {
                        viewModel.setTheme(candidate.id)
                    }
                }
            }
        }
    }
}

private struct ThemeCard: View {
    let candidate: PulseTheme
    let isSelected: Bool
    let style: PulseStyle
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Rectangle().fill(candidate.background.swiftUIColor).frame(height: 10)
                        .overlay(Rectangle().strokeBorder(candidate.foreground.swiftUIColor.opacity(0.25), lineWidth: 0.5))
                    Rectangle().fill(candidate.foreground.swiftUIColor).frame(height: 10)
                    Rectangle().fill(candidate.accent.swiftUIColor).frame(height: 10)
                    Rectangle().fill(candidate.urgent.swiftUIColor).frame(height: 10)
                    Rectangle().fill(candidate.green.swiftUIColor).frame(height: 10)
                }

                HStack {
                    Text(candidate.name)
                        .font(PulseStyle.fontBodySmallBold)
                        .foregroundColor(isSelected ? style.accent : style.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(style.accent)
                    }
                }
            }
            .padding(10)
            .background(isSelected ? style.tileHoverFill : (isHovered ? style.hoverFill : style.tileFill))
            .overlay(
                Rectangle()
                    .strokeBorder(isSelected ? style.accent : (isHovered ? style.normalBorder : Color.clear), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Settings Subview

struct SettingsView: View {
    @ObservedObject var viewModel: AgentsViewModel
    let style: PulseStyle
    let onQuit: () -> Void

    @State private var recordingTarget: HotKeyTarget? = nil

    enum HotKeyTarget {
        case togglePanel
        case launchAgent
    }

    var body: some View {
        let l10n = viewModel.l10n

        VStack(alignment: .leading, spacing: 14) {
            PanelSeparator(style: style)
            PanelSectionHeader(text: l10n.globalShortcutsHeader, style: style)

            HotKeyRecorderRow(
                title: l10n.togglePanelTitle,
                subtitle: l10n.togglePanelSubtitle,
                binding: viewModel.settings.togglePanelHotKey,
                isRecording: recordingTarget == .togglePanel,
                style: style,
                l10n: l10n,
                onStartRecord: { startRecording(.togglePanel) },
                onToggleEnabled: { enabled in
                    viewModel.updateSettings { $0.togglePanelHotKey.enabled = enabled }
                },
                onCapture: { newBinding in
                    viewModel.updateSettings { $0.togglePanelHotKey = newBinding }
                    stopRecording()
                },
                onCancel: { stopRecording() }
            )

            HotKeyRecorderRow(
                title: l10n.launchDefaultTitle,
                subtitle: l10n.launchDefaultSubtitle(viewModel.defaultProvider.displayName),
                binding: viewModel.settings.launchDefaultAgentHotKey,
                isRecording: recordingTarget == .launchAgent,
                style: style,
                l10n: l10n,
                onStartRecord: { startRecording(.launchAgent) },
                onToggleEnabled: { enabled in
                    viewModel.updateSettings { $0.launchDefaultAgentHotKey.enabled = enabled }
                },
                onCapture: { newBinding in
                    viewModel.updateSettings { $0.launchDefaultAgentHotKey = newBinding }
                    stopRecording()
                },
                onCancel: { stopRecording() }
            )

            if viewModel.settings.togglePanelHotKey != .defaultTogglePanel
                || viewModel.settings.launchDefaultAgentHotKey != .defaultLaunchAgent {
                OptionPill(title: l10n.resetShortcuts, active: false, style: style) {
                    stopRecording()
                    viewModel.updateSettings {
                        $0.togglePanelHotKey = .defaultTogglePanel
                        $0.launchDefaultAgentHotKey = .defaultLaunchAgent
                    }
                }
            }

            PanelSeparator(style: style)
            PanelSectionHeader(text: l10n.displayAndPollingHeader, style: style)

            // Language selector (System / Português / English)
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.languageTitle)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                HStack(spacing: 6) {
                    ForEach([
                        (AppLanguage.system, l10n.langSystem),
                        (AppLanguage.ptBR, l10n.langPortuguese),
                        (AppLanguage.en, l10n.langEnglish)
                    ], id: \.0) { item in
                        let active = viewModel.settings.language == item.0
                        OptionPill(title: item.1, active: active, style: style) {
                            viewModel.updateSettings { $0.language = item.0 }
                        }
                    }
                }
            }

            SettingsToggleRow(
                title: l10n.showMenuBarPctTitle,
                subtitle: l10n.showMenuBarPctSubtitle,
                isOn: viewModel.settings.showMenuBarPercentages,
                style: style
            ) { newValue in
                viewModel.updateSettings { $0.showMenuBarPercentages = newValue }
            }

            SettingsToggleRow(
                title: l10n.inlinePctTitle,
                subtitle: l10n.inlinePctSubtitle,
                isOn: viewModel.settings.showInlinePercentages,
                style: style
            ) { newValue in
                viewModel.updateSettings { $0.showInlinePercentages = newValue }
            }

            SettingsToggleRow(
                title: l10n.checkUpdatesTitle,
                subtitle: l10n.checkUpdatesSubtitle,
                isOn: viewModel.settings.checkForUpdates,
                style: style
            ) { newValue in
                viewModel.setCheckForUpdates(newValue)
            }

            // Refresh interval selector
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.refreshIntervalTitle)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                HStack(spacing: 6) {
                    ForEach([300, 900, 1800], id: \.self) { sec in
                        let label = "\(sec / 60)m"
                        let active = viewModel.settings.refreshIntervalSeconds == sec
                        OptionPill(title: label, active: active, style: style) {
                            viewModel.updateSettings { $0.refreshIntervalSeconds = sec }
                        }
                    }
                }
            }

            // Alarm threshold selector
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.alarmThresholdTitle)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                HStack(spacing: 6) {
                    ForEach([80, 90, 95], id: \.self) { pct in
                        let active = viewModel.settings.alarmThresholdPercent == pct
                        OptionPill(title: "\(pct)%", active: active, style: style) {
                            viewModel.updateSettings { $0.alarmThresholdPercent = pct }
                        }
                    }
                }
            }

            // Preferred terminal selector
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.terminalLauncherTitle)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                HStack(spacing: 6) {
                    ForEach([("auto", "Auto"), ("ghostty", "Ghostty"), ("terminal", "Terminal"), ("iterm", "iTerm")], id: \.0) { item in
                        let active = viewModel.settings.preferredTerminal == item.0
                        OptionPill(title: item.1, active: active, style: style) {
                            viewModel.updateSettings { $0.preferredTerminal = item.0 }
                        }
                    }
                }
            }

            PanelSeparator(style: style)

            HStack(spacing: 10) {
                QuickActionTile(
                    systemName: "folder",
                    title: l10n.stateDirButton,
                    style: style
                ) {
                    viewModel.openStateFolder()
                }

                QuickActionTile(
                    systemName: "power",
                    title: l10n.quitAppButton,
                    style: style
                ) {
                    onQuit()
                }
            }

            let toggleHint = viewModel.settings.togglePanelHotKey.enabled ? viewModel.settings.togglePanelHotKey.displayString : "off"
            let launchHint = viewModel.settings.launchDefaultAgentHotKey.enabled ? viewModel.settings.launchDefaultAgentHotKey.displayString : "off"
            Text(l10n.settingsFooter(version: TokenPulseVersion.current, toggleHint: toggleHint, launchHint: launchHint))
                .font(PulseStyle.font(size: 9))
                .foregroundColor(style.dim)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording(_ target: HotKeyTarget) {
        if recordingTarget == target {
            stopRecording()
        } else {
            recordingTarget = target
            viewModel.isRecordingHotKey = true
        }
    }

    private func stopRecording() {
        recordingTarget = nil
        viewModel.isRecordingHotKey = false
    }
}

private struct HotKeyRecorderRow: View {
    let title: String
    let subtitle: String
    let binding: HotKeyBinding
    let isRecording: Bool
    let style: PulseStyle
    let l10n: L10n
    let onStartRecord: () -> Void
    let onToggleEnabled: (Bool) -> Void
    let onCapture: (HotKeyBinding) -> Void
    let onCancel: () -> Void

    @State private var isHovered = false
    @State private var keyMonitor: Any? = nil

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                Text(subtitle)
                    .font(PulseStyle.font(size: 9))
                    .foregroundColor(style.dim)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Shortcut keycap recorder button
            Button(action: onStartRecord) {
                Text(isRecording ? l10n.pressKeys : binding.displayString)
                    .font(PulseStyle.fontCaptionBold)
                    .foregroundColor(isRecording ? style.accent : (binding.enabled ? style.foreground : style.dim))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isRecording ? style.tileHoverFill : (isHovered ? style.hoverFill : style.tileFill))
                    .overlay(
                        Rectangle()
                            .strokeBorder(isRecording ? style.accent : (isHovered ? style.normalBorder : style.separator), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(isRecording ? l10n.tipRecordingHotKey : l10n.tipRecordHotKey)

            // Enable/disable toggle pill
            Button {
                onToggleEnabled(!binding.enabled)
            } label: {
                Text(binding.enabled ? "ON" : "OFF")
                    .font(PulseStyle.font(size: 9, bold: true))
                    .foregroundColor(binding.enabled ? style.accent : style.dim)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(binding.enabled ? style.tileHoverFill : style.tileFill)
                    .overlay(
                        Rectangle()
                            .strokeBorder(binding.enabled ? style.accent : style.separator, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
        .onChange(of: isRecording) { _, nowRecording in
            if nowRecording {
                installMonitor()
            } else {
                removeMonitor()
            }
        }
        .onDisappear {
            removeMonitor()
        }
    }

    private func installMonitor() {
        removeMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels recording
            if event.keyCode == 53 {
                onCancel()
                return nil
            }
            // Ignore bare modifier presses
            let modifierOnlyKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
            if modifierOnlyKeyCodes.contains(event.keyCode) {
                return nil
            }

            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
            var carbonMods: UInt32 = 0
            if flags.contains(.control) { carbonMods |= HotKeyBinding.controlMask }
            if flags.contains(.option)  { carbonMods |= HotKeyBinding.optionMask }
            if flags.contains(.shift)   { carbonMods |= HotKeyBinding.shiftMask }
            if flags.contains(.command) { carbonMods |= HotKeyBinding.cmdMask }

            // Require at least one primary modifier (⌃, ⌥, or ⌘) so bare letters aren't hijacked
            let hasPrimaryMod = (carbonMods & (HotKeyBinding.controlMask | HotKeyBinding.optionMask | HotKeyBinding.cmdMask)) != 0
            guard hasPrimaryMod else { return nil }

            onCapture(HotKeyBinding(keyCode: UInt32(event.keyCode), modifiers: carbonMods, enabled: true))
            return nil
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    let isOn: Bool
    let style: PulseStyle
    let onToggle: (Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            onToggle(!isOn)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PulseStyle.fontBodySmall)
                        .foregroundColor(style.foreground)
                    Text(subtitle)
                        .font(PulseStyle.font(size: 9))
                        .foregroundColor(style.dim)
                }
                Spacer()
                Text(isOn ? "ON" : "OFF")
                    .font(PulseStyle.fontCaptionBold)
                    .foregroundColor(isOn ? style.accent : style.dim)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isOn ? style.tileHoverFill : style.tileFill)
                    .overlay(
                        Rectangle()
                            .strokeBorder(isOn ? style.accent : style.separator, lineWidth: 1)
                    )
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct OptionPill: View {
    let title: String
    let active: Bool
    let style: PulseStyle
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(active ? PulseStyle.fontCaptionBold : PulseStyle.fontCaption)
                .foregroundColor(active ? style.accent : (isHovered ? style.foreground : style.dim))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(active ? style.tileHoverFill : (isHovered ? style.hoverFill : style.tileFill))
                .overlay(
                    Rectangle()
                        .strokeBorder(active ? style.accent : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
