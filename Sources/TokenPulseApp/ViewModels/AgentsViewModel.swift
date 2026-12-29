import Foundation
import SwiftUI
import AppKit
import Combine
import TokenPulseCore

enum PanelPage: Equatable {
    case index
    case add
    case breakdown
    case themes
    case settings
}

@MainActor
final class AgentsViewModel: ObservableObject {
    /// The agents on the panel. `allRecords` also has the ones not listed.
    @Published var records: [UsageRecord] = []
    @Published private(set) var allRecords: [UsageRecord] = []
    /// False until the first look for accounts ends, so a new install doesn't flash the picker.
    @Published var hasLoaded: Bool = false
    /// The agent whose install step is showing on the add page.
    @Published var installing: ProviderID? = nil
    @Published var settings: AppSettings
    @Published var activePage: PanelPage = .index {
        didSet { if activePage != .add { installing = nil } }
    }
    @Published var expandedProviderId: String? = nil
    @Published var selectedBreakdownProviderId: String? = nil
    @Published var isRefreshing: Bool = false
    @Published var lastRefreshedAt: Date? = nil
    @Published var now: Date = Date()
    @Published var shownPhrase: String = ""
    @Published var metaOpacity: Double = 1.0
    @Published var highlightedIndex: Int? = nil
    @Published var isPanelOpen: Bool = false
    @Published var isRecordingHotKey: Bool = false

    private let coordinator: UsageCoordinator
    private let stateStore: StateStore
    private var phraseIndex: Int = 0
    private var refreshTimer: Timer?
    private var clockTimer: Timer?
    private var phraseTimer: Timer?
    private var retryTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?
    private var lastUpdateAttempt: Date? = nil

    var theme: PulseTheme {
        PulseTheme.theme(id: settings.themeId)
    }

    var style: PulseStyle {
        PulseStyle(theme: theme)
    }

    var l10n: L10n {
        L10n(preference: settings.language)
    }

    var summaryPhrases: [String] {
        PulseFormatting.summaryPhrases(from: records, l10n: l10n)
    }

    /// With nothing on the panel, the first page is the picker itself.
    var isBlankSlate: Bool { activePage == .index && records.isEmpty }

    var heroTitle: String {
        if isBlankSlate && hasLoaded { return l10n.heroSetUp }
        switch activePage {
        case .add: return installing?.displayName ?? l10n.heroAdd
        case .index: return l10n.heroAgents
        case .breakdown: return l10n.heroBreakdown
        case .themes: return l10n.heroThemes
        case .settings: return l10n.heroSettings
        }
    }

    var heroMeta: String {
        if isBlankSlate { return l10n.addMeta }
        switch activePage {
        case .add: return l10n.addMeta
        case .index:
            return shownPhrase.isEmpty ? l10n.heroFallbackMeta : shownPhrase.uppercased()
        case .breakdown:
            let totalWeek = records.reduce(0) { $0 + $1.weekTotalTokens }
            return l10n.tokensThisWeek(PulseFormatting.formatTokenCount(totalWeek)).uppercased()
        case .themes:
            return l10n.activeThemeMeta(theme.name)
        case .settings:
            return l10n.settingsMeta
        }
    }

    /// Newer published version, or nil when up to date or when the user turned the notice off.
    var availableUpdate: String? {
        guard settings.checkForUpdates,
              UpdateChecker.isNewer(settings.latestKnownVersion, than: TokenPulseVersion.current) else { return nil }
        return settings.latestKnownVersion
    }

    var isAnyAlarming: Bool {
        let threshold = Double(settings.alarmThresholdPercent) / 100.0
        return records.contains { $0.isAlarming(threshold: threshold, at: now) }
    }

    var menuBarLabel: String {
        guard settings.showMenuBarPercentages else { return "" }
        let parts: [String] = records.compactMap { rec in
            guard let best = rec.bindingWindow(at: now) else { return nil }
            let prefix: String
            switch rec.id {
            case ProviderID.claude.rawValue: prefix = "C"
            case ProviderID.agy.rawValue: prefix = "A"
            case ProviderID.codex.rawValue: prefix = "X"
            default: prefix = String(rec.name.prefix(1)).uppercased()
            }
            return "\(prefix) \(Int(round(best.percent * 100)))%"
        }
        return parts.joined(separator: " · ")
    }

    init(coordinator: UsageCoordinator = UsageCoordinator(), autoStart: Bool = true) {
        self.coordinator = coordinator
        self.stateStore = coordinator.stateStore
        let loaded = coordinator.stateStore.loadSettings()
        self.settings = loaded
        show(coordinator.loadCachedRecords(order: loaded.providerOrder))
        updateShownPhrase()

        if autoStart {
            startBackgroundRefreshTimer()
            Task { [weak self] in
                await self?.refresh(force: false, limitsOnly: false)
            }
        }
    }

    func panelOpened() {
        isPanelOpen = true
        now = Date()
        startOpenTimers()
        Task { [weak self] in
            // Defer slightly so opening animation stays crisp, matching Panel.qml openRefresh
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard let self, self.isPanelOpen else { return }
            await self.refresh(force: false, limitsOnly: true)
        }
    }

    func panelClosed() {
        isPanelOpen = false
        stopOpenTimers()
    }

    func refreshNow() {
        Task { [weak self] in
            await self?.refresh(force: true, limitsOnly: false)
        }
    }

    func refresh(force: Bool, limitsOnly: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        let updated = await coordinator.refreshAll(
            force: force,
            limitsOnly: limitsOnly,
            order: settings.providerOrder,
            allowClaudeKeychain: settings.useClaudeKeychain,
            excluding: settings.removedProviders
        )
        show(updated)
        hasLoaded = true
        lastRefreshedAt = Date()
        now = Date()
        isRefreshing = false
        updateShownPhrase()
        scheduleRetryIfAdvised()
        startBackgroundRefreshTimer()
        await checkForUpdatesIfDue()
    }

    /// Checks at most once a day, and waits an hour before retrying after a failure.
    private func checkForUpdatesIfDue() async {
        guard settings.checkForUpdates, UpdateChecker.isDue(lastCheckedAt: settings.lastUpdateCheckAt) else { return }
        if let last = lastUpdateAttempt, Date().timeIntervalSince(last) < 3600 { return }
        lastUpdateAttempt = Date()
        let latest = await Task.detached(priority: .utility) { UpdateChecker.fetchLatestVersion() }.value
        guard let latest else { return }
        settings.latestKnownVersion = latest
        settings.lastUpdateCheckAt = Date().timeIntervalSince1970
        stateStore.saveSettings(settings)
    }

    func setCheckForUpdates(_ enabled: Bool) {
        updateSettings { $0.checkForUpdates = enabled }
        if enabled {
            Task { [weak self] in await self?.checkForUpdatesIfDue() }
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(UpdateChecker.downloadPage)
    }

    func setTheme(_ id: String) {
        settings.themeId = id
        stateStore.saveSettings(settings)
    }

    func setDefaultProvider(_ id: String) {
        settings.defaultProviderId = id
        stateStore.saveSettings(settings)
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        let prevLang = settings.language
        mutate(&settings)
        stateStore.saveSettings(settings)
        if settings.language != prevLang {
            updateShownPhrase()
        }
        startBackgroundRefreshTimer()
    }

    private func show(_ updated: [UsageRecord]) {
        allRecords = updated
        records = UsageCoordinator.orderRecords(settings.visibleRecords(from: updated), by: settings.providerOrder)
    }

    // MARK: - Adding & Removing Agents

    var defaultProviderId: String {
        settings.effectiveDefaultProviderId(among: records)
    }

    func isListed(_ provider: ProviderID) -> Bool {
        records.contains { $0.id == provider.rawValue }
    }

    /// Lists a signed-in agent right away. Otherwise returns true when it opened the terminal to sign in.
    @discardableResult
    func add(_ provider: ProviderID) -> Bool {
        if allRecords.first(where: { $0.id == provider.rawValue })?.isConnected == true {
            list(provider)
            activePage = .index
            refreshNow()
            return false
        }
        guard ProcessRunner.isInstalled(provider.cliCommand) else {
            activePage = .add
            installing = provider
            return false
        }
        signIn(provider, command: provider.loginCommand)
        return true
    }

    func signIn(_ provider: ProviderID, command: String) {
        list(provider)
        activePage = .index
        TerminalLauncher.launch(command: command, preferredTerminal: settings.preferredTerminal)
        watchSignIn(provider)
    }

    func remove(_ id: String) {
        if expandedProviderId == id { expandedProviderId = nil }
        if selectedBreakdownProviderId == id { selectedBreakdownProviderId = nil }
        highlightedIndex = nil
        updateSettings { $0.removeProvider(id) }
        show(allRecords)
        updateShownPhrase()
    }

    private func list(_ provider: ProviderID) {
        updateSettings { $0.addProvider(provider.rawValue) }
        show(allRecords)
    }

    /// Looks for the finished sign-in every few seconds, for up to ten minutes.
    private func watchSignIn(_ provider: ProviderID) {
        signInTask?.cancel()
        signInTask = Task { [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self, !self.settings.removedProviders.contains(provider.rawValue) else { return }
                let record = await self.coordinator.refreshOne(provider, allowClaudeKeychain: self.settings.useClaudeKeychain)
                guard !Task.isCancelled else { return }
                self.show(self.allRecords.map { $0.id == record.id ? record : $0 })
                if record.isConnected { return }
            }
        }
    }

    func moveProvider(id: String, delta: Int) {
        var order = records.map(\.id)
        guard let from = order.firstIndex(of: id) else { return }
        let to = max(0, min(order.count - 1, from + delta))
        guard to != from else { return }
        let item = order.remove(at: from)
        order.insert(item, at: to)
        settings.providerOrder = order
        stateStore.saveSettings(settings)
        records = UsageCoordinator.orderRecords(records, by: order)
        highlightedIndex = to
    }

    func toggleExpanded(_ id: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            expandedProviderId = (expandedProviderId == id) ? nil : id
        }
    }

    func openBreakdown(for providerId: String? = nil) {
        selectedBreakdownProviderId = providerId
        activePage = .breakdown
    }

    var defaultProvider: ProviderID {
        ProviderID(rawValue: defaultProviderId) ?? .claude
    }

    func launchDefaultAgent() {
        TerminalLauncher.launch(command: defaultProvider.cliCommand, preferredTerminal: settings.preferredTerminal)
    }

    func launchProviderTerminal(_ record: UsageRecord) {
        guard let pid = record.providerID else { return }
        TerminalLauncher.launch(command: pid.cliCommand, preferredTerminal: settings.preferredTerminal)
    }

    func openStateFolder() {
        NSWorkspace.shared.open(PulsePaths.stateUsageDirectory)
    }

    // MARK: - Timers & Phrase Rotation (matching Panel.qml)

    private func startBackgroundRefreshTimer() {
        refreshTimer?.invalidate()
        let nearLimit = records.contains { rec in
            (rec.bindingWindow(at: now)?.percent ?? 0) >= 0.80
        }
        let interval = nearLimit
            ? TimeInterval(min(180, settings.refreshIntervalSeconds))
            : TimeInterval(settings.refreshIntervalSeconds)

        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh(force: false, limitsOnly: nearLimit)
            }
        }
    }

    private func startOpenTimers() {
        stopOpenTimers()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.now = Date()
            }
        }
        phraseTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rotatePhrase()
            }
        }
    }

    private func stopOpenTimers() {
        clockTimer?.invalidate()
        clockTimer = nil
        phraseTimer?.invalidate()
        phraseTimer = nil
    }

    private func updateShownPhrase() {
        let phrases = summaryPhrases
        if phrases.isEmpty {
            shownPhrase = ""
        } else {
            shownPhrase = phrases[phraseIndex % phrases.count]
        }
    }

    private func rotatePhrase() {
        guard activePage == .index else { return }
        let phrases = summaryPhrases
        guard phrases.count > 1 else {
            updateShownPhrase()
            return
        }
        withAnimation(.easeOut(duration: 0.15)) {
            metaOpacity = 0.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self else { return }
            let latest = self.summaryPhrases
            if !latest.isEmpty {
                self.phraseIndex = (self.phraseIndex + 1) % latest.count
                self.shownPhrase = latest[self.phraseIndex]
            }
            withAnimation(.easeOut(duration: 0.20)) {
                self.metaOpacity = 1.0
            }
        }
    }

    private func scheduleRetryIfAdvised() {
        retryTask?.cancel()
        guard records.contains(where: \.retryAdvised) else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh(force: false, limitsOnly: true)
        }
    }
}

/// Launches the user's preferred macOS terminal (Ghostty, iTerm, or Terminal.app) with a CLI command,
/// preserving the user's real login shell (e.g. bash, zsh, fish) and interactive prompt setup (Starship, etc.).
enum TerminalLauncher {
    static func resolveLoginShell() -> String {
        if let pw = getpwuid(getuid()), let shellPtr = pw.pointee.pw_shell {
            let shell = String(cString: shellPtr)
            if !shell.isEmpty, FileManager.default.isExecutableFile(atPath: shell) {
                return shell
            }
        }
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           !envShell.isEmpty,
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        return "/bin/zsh"
    }

    static func launch(command: String, preferredTerminal: String = "auto") {
        let fm = FileManager.default
        let ghosttyPath = "/Applications/Ghostty.app"
        let itermPath = "/Applications/iTerm.app"

        let useGhostty = (preferredTerminal == "ghostty") || (preferredTerminal == "auto" && fm.fileExists(atPath: ghosttyPath))
        let useITerm = (preferredTerminal == "iterm") || (preferredTerminal == "auto" && !useGhostty && fm.fileExists(atPath: itermPath))

        if useGhostty, fm.fileExists(atPath: ghosttyPath) {
            let shell = resolveLoginShell()
            let shellName = URL(fileURLWithPath: shell).lastPathComponent
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")

            if shellName == "fish" {
                proc.arguments = [
                    "-na", "Ghostty", "--args",
                    "--working-directory=\(PulsePaths.homeDirectory.path)",
                    "-e", shell, "-l", "-i", "-c", "\(command); exec \(shell) -l -i"
                ]
            } else {
                // Use interactive login shell (-lic / -li) so ~/.bash_profile, ~/.zshrc,
                // PATH, and Starship prompt initialization (`[[ $- == *i* ]]`) all load cleanly.
                proc.arguments = [
                    "-na", "Ghostty", "--args",
                    "--working-directory=\(PulsePaths.homeDirectory.path)",
                    "-e", shell, "-lic", "\(command); exec \(shell) -li"
                ]
            }
            try? proc.run()
            return
        }

        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script: String
        if useITerm {
            script = """
            tell application "iTerm"
                activate
                set newWindow to (create window with default profile)
                tell current session of newWindow
                    write text "\(escaped)"
                end tell
            end tell
            """
        } else {
            script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }
}
