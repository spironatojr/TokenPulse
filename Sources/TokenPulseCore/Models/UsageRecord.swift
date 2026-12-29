import Foundation

public enum ProviderID: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude = "claude"
    case agy = "agy"
    case codex = "codex"
    case grok = "grok"
    case kimi = "kimi"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .agy: return "Antigravity"
        case .codex: return "Codex"
        case .grok: return "Grok"
        case .kimi: return "Kimi"
        }
    }

    public var cliCommand: String {
        switch self {
        case .claude: return "claude"
        case .agy: return "agy"
        case .codex: return "codex"
        case .grok: return "grok"
        case .kimi: return "kimi"
        }
    }

    public var loginCommand: String {
        switch self {
        case .claude: return "claude auth login"
        case .agy: return "agy login"
        case .codex: return "codex login"
        case .grok: return "grok login"
        case .kimi: return "kimi login"
        }
    }

    /// Each vendor's own installer. Only runs in the user's terminal, after they confirm.
    public var installCommand: String {
        switch self {
        case .claude: return "curl -fsSL https://claude.ai/install.sh | bash"
        case .agy: return "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        case .codex: return "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
        case .grok: return "curl -fsSL https://x.ai/cli/install.sh | bash"
        case .kimi: return "curl -fsSL https://code.kimi.com/kimi-code/install.sh | bash"
        }
    }

    /// Installs and signs in. The installers' folders join PATH because the open shell doesn't have them yet.
    public var installAndLoginCommand: String {
        "export PATH=\"$HOME/.local/bin:$HOME/.grok/bin:$HOME/.kimi-code/bin:$PATH\"; \(installCommand) && \(loginCommand)"
    }

    public var defaultAuthHelp: String {
        switch self {
        case .claude: return "Run `claude auth login` to restore authoritative usage."
        case .agy: return "Run `agy login` to sign in."
        case .codex: return "Run `codex login` to authenticate."
        case .grok: return "Run `grok login` to sign in."
        case .kimi: return "Run `kimi login` to sign in."
        }
    }
}

public struct LimitWindow: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(title)|\(label)" }
    public let label: String
    public let title: String
    /// Fraction consumed in [0.0, 1.0].
    public let percent: Double
    /// ISO 8601 UTC timestamp when this window resets, or empty string.
    public let resetsAt: String

    public init(label: String, title: String? = nil, percent: Double, resetsAt: String = "") {
        self.label = label
        let resolvedTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = resolvedTitle.isEmpty ? PulseFormatting.windowTitle(label) : resolvedTitle
        self.percent = max(0.0, min(1.0, percent))
        self.resetsAt = resetsAt
    }

    public var resetDate: Date? {
        PulseFormatting.parseISO8601(resetsAt)
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        guard let date = resetDate else { return false }
        return date <= now
    }

    public func effectivePercent(at now: Date = Date()) -> Double {
        isExpired(at: now) ? 0.0 : percent
    }

    public func resetRemainingSeconds(at now: Date = Date()) -> TimeInterval? {
        guard let date = resetDate else { return nil }
        let delta = date.timeIntervalSince(now)
        return delta > 0 ? delta : nil
    }
}

public struct ScopedLimitMarker: Equatable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let percent: Double
    public let resetsAt: String

    public init(title: String, percent: Double, resetsAt: String) {
        self.title = title
        self.percent = max(0.0, min(1.0, percent))
        self.resetsAt = resetsAt
    }
}

public struct DisplayLimitWindow: Equatable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let percent: Double
    public let resetsAt: String
    public let scoped: [ScopedLimitMarker]

    public var isAlarming: Bool { percent >= 0.9 }

    public func resetRemainingSeconds(at now: Date = Date()) -> TimeInterval? {
        guard let date = PulseFormatting.parseISO8601(resetsAt) else { return nil }
        let delta = date.timeIntervalSince(now)
        return delta > 0 ? delta : nil
    }
}

public struct TokenBucket: Codable, Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadInputTokens: Int
    public var cacheCreationInputTokens: Int

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadInputTokens: Int = 0,
        cacheCreationInputTokens: Int = 0
    ) {
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cacheReadInputTokens = max(0, cacheReadInputTokens)
        self.cacheCreationInputTokens = max(0, cacheCreationInputTokens)
    }

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadInputTokens + cacheCreationInputTokens
    }

    public mutating func add(_ other: TokenBucket) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cacheReadInputTokens += other.cacheReadInputTokens
        cacheCreationInputTokens += other.cacheCreationInputTokens
    }
}

public struct DailyTokens: Codable, Equatable, Sendable, Identifiable {
    public var id: String { date }
    /// Local calendar date "YYYY-MM-DD".
    public let date: String
    /// Daily token total stored in `messageCount`.
    public var messageCount: Int

    public init(date: String, messageCount: Int) {
        self.date = date
        self.messageCount = max(0, messageCount)
    }
}

public struct ResetCredits: Codable, Equatable, Sendable {
    public let available: Int
    public let nextExpiresAt: String

    public init(available: Int, nextExpiresAt: String = "") {
        self.available = max(0, available)
        self.nextExpiresAt = nextExpiresAt
    }
}

public struct UsageRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var updatedAt: String
    public var ready: Bool
    public var hasLocalStats: Bool
    public var hasPromptStats: Bool
    public var tierLabel: String
    public var accountName: String
    public var usageStatusText: String
    public var authHelpText: String
    public var limits: [LimitWindow]
    public var limitsStale: Bool
    public var limitsFetchedAt: Double
    public var retryAdvised: Bool
    public var resetCredits: ResetCredits?

    public var todayPrompts: Int
    public var todaySessions: Int
    public var todayTotalTokens: Int
    public var todayTokensByModel: [String: Int]
    public var recentDays: [DailyTokens]
    public var totalPrompts: Int
    public var totalSessions: Int
    public var activeDays: Int
    public var activeDates: [String]
    public var modelUsage: [String: TokenBucket]

    public var providerID: ProviderID? { ProviderID(rawValue: id) }

    public init(
        id: String,
        name: String,
        updatedAt: String = PulseFormatting.iso8601Now(),
        ready: Bool = false,
        hasLocalStats: Bool = false,
        hasPromptStats: Bool = true,
        tierLabel: String = "",
        accountName: String = "",
        usageStatusText: String = "",
        authHelpText: String = "",
        limits: [LimitWindow] = [],
        limitsStale: Bool = false,
        limitsFetchedAt: Double = 0,
        retryAdvised: Bool = false,
        resetCredits: ResetCredits? = nil,
        todayPrompts: Int = 0,
        todaySessions: Int = 0,
        todayTotalTokens: Int = 0,
        todayTokensByModel: [String: Int] = [:],
        recentDays: [DailyTokens] = [],
        totalPrompts: Int = 0,
        totalSessions: Int = 0,
        activeDays: Int = 0,
        activeDates: [String] = [],
        modelUsage: [String: TokenBucket] = [:]
    ) {
        self.id = id
        self.name = name
        self.updatedAt = updatedAt
        self.ready = ready
        self.hasLocalStats = hasLocalStats
        self.hasPromptStats = hasPromptStats
        self.tierLabel = tierLabel
        self.accountName = accountName
        self.usageStatusText = usageStatusText
        self.authHelpText = authHelpText
        self.limits = limits
        self.limitsStale = limitsStale
        self.limitsFetchedAt = limitsFetchedAt
        self.retryAdvised = retryAdvised
        self.resetCredits = resetCredits
        self.todayPrompts = todayPrompts
        self.todaySessions = todaySessions
        self.todayTotalTokens = todayTotalTokens
        self.todayTokensByModel = todayTokensByModel
        self.recentDays = recentDays
        self.totalPrompts = totalPrompts
        self.totalSessions = totalSessions
        self.activeDays = activeDays
        self.activeDates = activeDates
        self.modelUsage = modelUsage
    }

    public var totalTokensAllTime: Int {
        modelUsage.values.reduce(0) { $0 + $1.totalTokens }
    }

    public var weekTotalTokens: Int {
        recentDays.reduce(0) { $0 + $1.messageCount }
    }

    public var isSignedOut: Bool {
        usageStatusText == "Sign-in expired" || usageStatusText == "Waiting for auth"
    }

    /// Whether this Mac has an account or history for the provider, not just its CLI.
    public var isInUse: Bool {
        guard ready else { return false }
        return totalSessions > 0 || totalPrompts > 0 || !modelUsage.isEmpty
            || !limits.isEmpty || !tierLabel.isEmpty || !accountName.isEmpty
            || usageStatusText == "Limits paused"
    }

    /// Signed in, so adding it to the panel needs no terminal.
    public var isConnected: Bool { isInUse && !isSignedOut }

    /// Attaches model-scoped windows
    /// ("Opus Weekly", "Claude/GPT Session") as tick markers onto matching base rows.
    public func displayWindows(at now: Date = Date()) -> [DisplayLimitWindow] {
        struct WorkingWindow {
            var title: String
            var percent: Double
            var resetsAt: String
            var scoped: [ScopedLimitMarker]
        }

        let normalized: [(title: String, percent: Double, resetsAt: String)] = limits.map { w in
            let expired = w.isExpired(at: now)
            return (
                title: w.title,
                percent: expired ? 0.0 : w.percent,
                resetsAt: expired ? "" : w.resetsAt
            )
        }

        var baseRows: [WorkingWindow] = []
        var baseIndexByTitle: [String: Int] = [:]

        for item in normalized {
            if PulseFormatting.scopedPart(item.title) != nil { continue }
            if baseIndexByTitle[item.title] == nil {
                baseIndexByTitle[item.title] = baseRows.count
                baseRows.append(WorkingWindow(title: item.title, percent: item.percent, resetsAt: item.resetsAt, scoped: []))
            }
        }

        for item in normalized {
            guard let part = PulseFormatting.scopedPart(item.title) else { continue }
            if let idx = baseIndexByTitle[part.window] {
                baseRows[idx].scoped.append(ScopedLimitMarker(title: part.model, percent: item.percent, resetsAt: item.resetsAt))
            } else {
                baseRows.append(WorkingWindow(title: item.title, percent: item.percent, resetsAt: item.resetsAt, scoped: []))
            }
        }

        return baseRows.map {
            DisplayLimitWindow(title: $0.title, percent: $0.percent, resetsAt: $0.resetsAt, scoped: $0.scoped)
        }
    }

    public func bindingWindow(at now: Date = Date()) -> DisplayLimitWindow? {
        displayWindows(at: now).max(by: { $0.percent < $1.percent })
    }

    public func isAlarming(threshold: Double = 0.9, at now: Date = Date()) -> Bool {
        guard let best = bindingWindow(at: now) else { return false }
        return best.percent >= threshold
    }
}

/// Aggregated statistics builder for local session and token stats.
public final class LocalStatsAccumulator {
    public let todayKey: String
    public let recentDates: [String]
    private var recentSet: Set<String>

    public private(set) var todayPrompts: Int = 0
    public private(set) var todaySessions: Set<String> = []
    public private(set) var totalPrompts: Int = 0
    public private(set) var totalSessions: Set<String> = []
    public private(set) var activeDates: Set<String> = []
    public private(set) var todayTotalTokens: Int = 0
    public private(set) var todayTokensByModel: [String: Int] = [:]
    public private(set) var recentTokensByDate: [String: Int] = [:]
    public private(set) var modelUsage: [String: TokenBucket] = [:]

    public init(referenceDate: Date = Date()) {
        self.todayKey = PulseFormatting.localDateString(referenceDate)
        self.recentDates = PulseFormatting.recentLocalDateStrings(days: 7, referenceDate: referenceDate)
        self.recentSet = Set(recentDates)
        for d in recentDates {
            recentTokensByDate[d] = 0
        }
    }

    public func addTokens(
        day: String?,
        session: String?,
        model: String,
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheWrite: Int
    ) {
        let safeIn = max(0, input)
        let safeOut = max(0, output)
        let safeCR = max(0, cacheRead)
        let safeCW = max(0, cacheWrite)
        let sum = safeIn + safeOut + safeCR + safeCW
        if sum == 0 { return }

        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "unknown" : model
        var bucket = modelUsage[modelName] ?? TokenBucket()
        bucket.inputTokens += safeIn
        bucket.outputTokens += safeOut
        bucket.cacheReadInputTokens += safeCR
        bucket.cacheCreationInputTokens += safeCW
        modelUsage[modelName] = bucket

        if let session, !session.isEmpty {
            totalSessions.insert(session)
            if day == todayKey {
                todaySessions.insert(session)
            }
        }

        if let day, !day.isEmpty {
            activeDates.insert(day)
            if recentSet.contains(day) {
                recentTokensByDate[day, default: 0] += sum
            }
            if day == todayKey {
                todayTotalTokens += sum
                todayTokensByModel[modelName, default: 0] += sum
            }
        }
    }

    public func addPrompts(day: String?, session: String?, count: Int = 1) {
        if let session, !session.isEmpty {
            totalSessions.insert(session)
            if day == todayKey {
                todaySessions.insert(session)
            }
        }
        guard count > 0 else { return }
        totalPrompts += count
        if let day, !day.isEmpty {
            activeDates.insert(day)
            if day == todayKey {
                todayPrompts += count
            }
        }
    }

    public func apply(to record: inout UsageRecord) {
        record.todayPrompts = todayPrompts
        record.todaySessions = todaySessions.count
        record.todayTotalTokens = todayTotalTokens
        record.todayTokensByModel = todayTokensByModel
        record.recentDays = recentDates.map { DailyTokens(date: $0, messageCount: recentTokensByDate[$0] ?? 0) }
        record.totalPrompts = totalPrompts
        record.totalSessions = totalSessions.count
        record.activeDates = activeDates.sorted()
        record.activeDays = activeDates.count
        record.modelUsage = modelUsage
        record.hasLocalStats = totalPrompts > 0 || !totalSessions.isEmpty || !modelUsage.isEmpty
    }
}
