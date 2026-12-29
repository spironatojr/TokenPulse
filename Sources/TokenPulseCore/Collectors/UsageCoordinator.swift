import Foundation

/// Runs the provider collectors concurrently, persists local
/// JSON state records under `~/.local/state/tokenpulse/usage/`, and returns ordered records.
public final class UsageCoordinator: Sendable {
    public let stateStore: StateStore
    public let claudeCollector: ClaudeCodeCollector
    public let antigravityCollector: AntigravityCollector
    public let codexCollector: CodexCollector
    public let grokCollector: GrokCollector
    public let kimiCollector: KimiCollector

    public init(
        stateStore: StateStore = StateStore(),
        claudeCollector: ClaudeCodeCollector = ClaudeCodeCollector(),
        antigravityCollector: AntigravityCollector = AntigravityCollector(),
        codexCollector: CodexCollector = CodexCollector(),
        grokCollector: GrokCollector = GrokCollector(),
        kimiCollector: KimiCollector = KimiCollector()
    ) {
        self.stateStore = stateStore
        self.claudeCollector = claudeCollector
        self.antigravityCollector = antigravityCollector
        self.codexCollector = codexCollector
        self.grokCollector = grokCollector
        self.kimiCollector = kimiCollector
    }

    /// Loads cached state records immediately for instant zero-latency panel open.
    public func loadCachedRecords(order: [String]) -> [UsageRecord] {
        let map: [String: UsageRecord] = Dictionary(uniqueKeysWithValues: ProviderID.allCases.map { pid in
            let existing = stateStore.readRecord(id: pid.rawValue)
                ?? UsageRecord(id: pid.rawValue, name: pid.displayName, ready: false)
            return (pid.rawValue, existing)
        })
        return Self.orderRecords(Array(map.values), by: order)
    }

    /// Runs the collectors concurrently off the main thread. Providers in `excluding` keep their last saved record.
    public func refreshAll(
        force: Bool = false,
        limitsOnly: Bool = false,
        order: [String],
        allowClaudeKeychain: Bool = false,
        excluding: [String] = []
    ) async -> [UsageRecord] {
        let skipped = Set(excluding)
        let records = await withTaskGroup(of: UsageRecord.self) { group in
            for provider in ProviderID.allCases where !skipped.contains(provider.rawValue) {
                group.addTask { [self] in
                    let record = collect(provider, force: force, limitsOnly: limitsOnly, allowClaudeKeychain: allowClaudeKeychain)
                    stateStore.writeRecord(record)
                    return record
                }
            }
            return await group.reduce(into: [UsageRecord]()) { $0.append($1) }
        }
        let kept = loadCachedRecords(order: order).filter { skipped.contains($0.id) }
        return Self.orderRecords(records + kept, by: order)
    }

    /// Collects one provider, such as while its sign-in finishes in the terminal.
    public func refreshOne(_ provider: ProviderID, allowClaudeKeychain: Bool = false) async -> UsageRecord {
        await Task.detached(priority: .userInitiated) { [self] in
            let record = collect(provider, force: false, limitsOnly: false, allowClaudeKeychain: allowClaudeKeychain)
            stateStore.writeRecord(record)
            return record
        }.value
    }

    private func collect(_ provider: ProviderID, force: Bool, limitsOnly: Bool, allowClaudeKeychain: Bool) -> UsageRecord {
        switch provider {
        case .claude:
            return ClaudeCodeCollector(
                claudeDir: claudeCollector.claudeDir,
                homeDir: claudeCollector.homeDir,
                cacheDirectory: claudeCollector.cacheDirectory,
                allowKeychain: allowClaudeKeychain
            ).collect(force: force, limitsOnly: limitsOnly)
        case .agy: return antigravityCollector.collect(force: force, limitsOnly: limitsOnly)
        case .codex: return codexCollector.collect(force: force, limitsOnly: limitsOnly)
        case .grok: return grokCollector.collect(force: force)
        case .kimi: return kimiCollector.collect(force: force)
        }
    }

    public static func orderRecords(_ records: [UsageRecord], by order: [String]) -> [UsageRecord] {
        records.sorted { a, b in
            let ia = order.firstIndex(of: a.id) ?? order.count
            let ib = order.firstIndex(of: b.id) ?? order.count
            if ia != ib { return ia < ib }
            return a.id < b.id
        }
    }
}
