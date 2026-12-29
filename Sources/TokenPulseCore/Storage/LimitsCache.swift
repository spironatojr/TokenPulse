import Foundation

public struct CachedLimitsPayload: Codable, Sendable {
    public let fetchedAtMs: Double
    public let limits: [LimitWindow]
    public let tierLabel: String
    public let accountName: String
    public let resetCredits: ResetCredits?

    public init(
        fetchedAtMs: Double,
        limits: [LimitWindow],
        tierLabel: String = "",
        accountName: String = "",
        resetCredits: ResetCredits? = nil
    ) {
        self.fetchedAtMs = fetchedAtMs
        self.limits = limits
        self.tierLabel = tierLabel
        self.accountName = accountName
        self.resetCredits = resetCredits
    }
}

/// Persists recent limit probe responses in `~/.cache/tokenpulse/` so repeated panel
/// opens don't hammer provider endpoints or blank out meters during transient failures.
public struct LimitsCache: Sendable {
    public static let defaultReuseSeconds: TimeInterval = 180
    public let fileURL: URL

    public init(providerId: String, cacheDirectory: URL? = nil) {
        let base = cacheDirectory ?? PulsePaths.cacheDirectory
        self.fileURL = base.appendingPathComponent("\(providerId)-limits.json")
    }

    public func load() -> CachedLimitsPayload? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(CachedLimitsPayload.self, from: data)
    }

    public func keptLimits(at now: Date = Date()) -> (limits: [LimitWindow], fetchedAtMs: Double, payload: CachedLimitsPayload?) {
        guard let payload = load() else { return ([], 0, nil) }
        let normalized = payload.limits.map { w in
            if w.isExpired(at: now) {
                return LimitWindow(label: w.label, title: w.title, percent: 0.0, resetsAt: "")
            }
            return w
        }
        return (normalized, payload.fetchedAtMs, payload)
    }

    public func isFresh(force: Bool, reuseSeconds: TimeInterval = defaultReuseSeconds, allowEmpty: Bool = false, at now: Date = Date()) -> Bool {
        guard !force, let payload = load() else { return false }
        if !allowEmpty && payload.limits.isEmpty { return false }
        let ageSeconds = (now.timeIntervalSince1970 * 1000.0 - payload.fetchedAtMs) / 1000.0
        return ageSeconds >= 0 && ageSeconds < reuseSeconds
    }

    public func isYoungerThan(_ seconds: TimeInterval, at now: Date = Date()) -> Bool {
        guard let payload = load() else { return false }
        let ageSeconds = (now.timeIntervalSince1970 * 1000.0 - payload.fetchedAtMs) / 1000.0
        return ageSeconds >= 0 && ageSeconds < seconds
    }

    @discardableResult
    public func save(
        limits: [LimitWindow],
        tierLabel: String = "",
        accountName: String = "",
        resetCredits: ResetCredits? = nil,
        at now: Date = Date()
    ) -> Double {
        let ts = now.timeIntervalSince1970 * 1000.0
        let payload = CachedLimitsPayload(
            fetchedAtMs: ts,
            limits: limits,
            tierLabel: tierLabel,
            accountName: accountName,
            resetCredits: resetCredits
        )
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
        return ts
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

public enum PulsePaths {
    public static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    public static var stateUsageDirectory: URL {
        let xdg = ProcessInfo.processInfo.environment["XDG_STATE_HOME"]
        let base = (xdg != nil && !xdg!.isEmpty) ? URL(fileURLWithPath: xdg!) : homeDirectory.appendingPathComponent(".local/state")
        return base.appendingPathComponent("tokenpulse/usage", isDirectory: true)
    }

    public static var stateAgentsDirectory: URL {
        stateUsageDirectory.deletingLastPathComponent()
    }

    public static var claudeTokenFile: URL {
        stateAgentsDirectory.appendingPathComponent("claude-token")
    }

    public static func saveClaudeToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        try? FileManager.default.createDirectory(at: stateAgentsDirectory, withIntermediateDirectories: true)
        if trimmed.isEmpty {
            try? FileManager.default.removeItem(at: claudeTokenFile)
            return
        }
        if let data = trimmed.data(using: .utf8) {
            try? data.write(to: claudeTokenFile, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: claudeTokenFile.path)
        }
    }

    public static func loadClaudeToken() -> String {
        guard let raw = try? String(contentsOf: claudeTokenFile, encoding: .utf8) else { return "" }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static var cacheDirectory: URL {
        let xdg = ProcessInfo.processInfo.environment["XDG_CACHE_HOME"]
        let base = (xdg != nil && !xdg!.isEmpty) ? URL(fileURLWithPath: xdg!) : homeDirectory.appendingPathComponent(".cache")
        return base.appendingPathComponent("tokenpulse", isDirectory: true)
    }
}

public struct HotKeyBinding: Codable, Equatable, Sendable {
    // Carbon modifier bitmask constants (matches <Carbon/HIToolbox/Events.h>)
    public static let cmdMask: UInt32 = 256       // cmdKey
    public static let shiftMask: UInt32 = 512     // shiftKey
    public static let optionMask: UInt32 = 2048   // optionKey
    public static let controlMask: UInt32 = 4096  // controlKey

    public var keyCode: UInt32
    public var modifiers: UInt32
    public var enabled: Bool

    public init(keyCode: UInt32, modifiers: UInt32, enabled: Bool = true) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.enabled = enabled
    }

    /// Control + Option + X (virtual keyCode 7)
    public static let defaultTogglePanel = HotKeyBinding(
        keyCode: 7,
        modifiers: controlMask | optionMask,
        enabled: true
    )

    /// Control + Option + A (virtual keyCode 0)
    public static let defaultLaunchAgent = HotKeyBinding(
        keyCode: 0,
        modifiers: controlMask | optionMask,
        enabled: true
    )

    public var displayString: String {
        var out = ""
        if (modifiers & Self.controlMask) != 0 { out += "⌃" }
        if (modifiers & Self.optionMask) != 0 { out += "⌥" }
        if (modifiers & Self.shiftMask) != 0 { out += "⇧" }
        if (modifiers & Self.cmdMask) != 0 { out += "⌘" }
        out += Self.keyLabel(for: keyCode)
        return out
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
            37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
            44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
            51: "⌫", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
            101: "F9", 103: "F11", 109: "F10", 111: "F12", 118: "F4",
            120: "F2", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var themeId: String
    public var providerOrder: [String]
    public var defaultProviderId: String
    public var refreshIntervalSeconds: Int
    public var showMenuBarPercentages: Bool
    public var showInlinePercentages: Bool
    public var alarmThresholdPercent: Int
    public var preferredTerminal: String
    public var useClaudeKeychain: Bool
    public var togglePanelHotKey: HotKeyBinding
    public var launchDefaultAgentHotKey: HotKeyBinding
    public var language: AppLanguage
    public var checkForUpdates: Bool
    /// Unix time of the last successful update check, and the version it found.
    public var lastUpdateCheckAt: Double
    public var latestKnownVersion: String
    /// Listed even without usage on this Mac.
    public var addedProviders: [String]
    /// Taken off the panel by the user, and not collected.
    public var removedProviders: [String]

    static let originalProviders = [ProviderID.claude.rawValue, ProviderID.agy.rawValue, ProviderID.codex.rawValue]

    public init(
        themeId: String = "tokyo-night",
        providerOrder: [String] = ProviderID.allCases.map(\.rawValue),
        defaultProviderId: String = ProviderID.claude.rawValue,
        refreshIntervalSeconds: Int = 900,
        showMenuBarPercentages: Bool = false,
        showInlinePercentages: Bool = false,
        alarmThresholdPercent: Int = 90,
        preferredTerminal: String = "auto",
        useClaudeKeychain: Bool = false,
        togglePanelHotKey: HotKeyBinding = .defaultTogglePanel,
        launchDefaultAgentHotKey: HotKeyBinding = .defaultLaunchAgent,
        language: AppLanguage = .system,
        checkForUpdates: Bool = true,
        lastUpdateCheckAt: Double = 0,
        latestKnownVersion: String = "",
        addedProviders: [String] = [],
        removedProviders: [String] = []
    ) {
        self.themeId = themeId
        self.providerOrder = providerOrder
        self.defaultProviderId = defaultProviderId
        self.refreshIntervalSeconds = max(60, refreshIntervalSeconds)
        self.showMenuBarPercentages = showMenuBarPercentages
        self.showInlinePercentages = showInlinePercentages
        self.alarmThresholdPercent = max(50, min(99, alarmThresholdPercent))
        self.preferredTerminal = preferredTerminal
        self.useClaudeKeychain = useClaudeKeychain
        self.togglePanelHotKey = togglePanelHotKey
        self.launchDefaultAgentHotKey = launchDefaultAgentHotKey
        self.language = language
        self.checkForUpdates = checkForUpdates
        self.lastUpdateCheckAt = lastUpdateCheckAt
        self.latestKnownVersion = latestKnownVersion
        self.addedProviders = addedProviders
        self.removedProviders = removedProviders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.themeId = try c.decodeIfPresent(String.self, forKey: .themeId) ?? "tokyo-night"
        self.providerOrder = try c.decodeIfPresent([String].self, forKey: .providerOrder) ?? ProviderID.allCases.map(\.rawValue)
        self.defaultProviderId = try c.decodeIfPresent(String.self, forKey: .defaultProviderId) ?? ProviderID.claude.rawValue
        self.refreshIntervalSeconds = max(60, try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 900)
        self.showMenuBarPercentages = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarPercentages) ?? false
        self.showInlinePercentages = try c.decodeIfPresent(Bool.self, forKey: .showInlinePercentages) ?? false
        self.alarmThresholdPercent = max(50, min(99, try c.decodeIfPresent(Int.self, forKey: .alarmThresholdPercent) ?? 90))
        self.preferredTerminal = try c.decodeIfPresent(String.self, forKey: .preferredTerminal) ?? "auto"
        self.useClaudeKeychain = try c.decodeIfPresent(Bool.self, forKey: .useClaudeKeychain) ?? false
        self.togglePanelHotKey = try c.decodeIfPresent(HotKeyBinding.self, forKey: .togglePanelHotKey) ?? .defaultTogglePanel
        self.launchDefaultAgentHotKey = try c.decodeIfPresent(HotKeyBinding.self, forKey: .launchDefaultAgentHotKey) ?? .defaultLaunchAgent
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        self.checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? true
        self.lastUpdateCheckAt = try c.decodeIfPresent(Double.self, forKey: .lastUpdateCheckAt) ?? 0
        self.latestKnownVersion = try c.decodeIfPresent(String.self, forKey: .latestKnownVersion) ?? ""
        // Settings from before 0.10.0 always listed these three.
        self.addedProviders = try c.decodeIfPresent([String].self, forKey: .addedProviders) ?? Self.originalProviders
        self.removedProviders = try c.decodeIfPresent([String].self, forKey: .removedProviders) ?? []
    }

    public mutating func addProvider(_ id: String) {
        removedProviders.removeAll { $0 == id }
        if !addedProviders.contains(id) { addedProviders.append(id) }
    }

    public mutating func removeProvider(_ id: String) {
        addedProviders.removeAll { $0 == id }
        if !removedProviders.contains(id) { removedProviders.append(id) }
    }

    public func visibleRecords(from records: [UsageRecord]) -> [UsageRecord] {
        records.filter { !removedProviders.contains($0.id) && (addedProviders.contains($0.id) || $0.isInUse) }
    }

    /// The chosen default agent, or the first listed one when that is not on the panel.
    public func effectiveDefaultProviderId(among visible: [UsageRecord]) -> String {
        if visible.contains(where: { $0.id == defaultProviderId }) { return defaultProviderId }
        return visible.first?.id ?? defaultProviderId
    }
}

public final class StateStore: Sendable {
    public let usageDirectory: URL
    public let settingsURL: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.usageDirectory = baseDirectory.appendingPathComponent("usage", isDirectory: true)
            self.settingsURL = baseDirectory.appendingPathComponent("macos-settings.json")
        } else {
            self.usageDirectory = PulsePaths.stateUsageDirectory
            self.settingsURL = PulsePaths.stateAgentsDirectory.appendingPathComponent("macos-settings.json")
        }
    }

    public func writeRecord(_ record: UsageRecord) {
        try? FileManager.default.createDirectory(at: usageDirectory, withIntermediateDirectories: true)
        let url = usageDirectory.appendingPathComponent("\(record.id).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(record) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func readRecord(id: String) -> UsageRecord? {
        let url = usageDirectory.appendingPathComponent("\(id).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UsageRecord.self, from: data)
    }

    public func loadSettings() -> AppSettings {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else {
            // Saved right away: the usage records written next would look like an older version's.
            var fresh = AppSettings()
            if AppSettings.originalProviders.contains(where: { readRecord(id: $0) != nil }) {
                fresh.addedProviders = AppSettings.originalProviders
            }
            saveSettings(fresh)
            return fresh
        }
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func saveSettings(_ settings: AppSettings) {
        try? FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: settingsURL, options: .atomic)
        }
    }
}
