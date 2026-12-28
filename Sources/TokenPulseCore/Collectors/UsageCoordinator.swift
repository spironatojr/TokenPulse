import Foundation

/// Runs Claude Code, Antigravity, and Codex collectors concurrently, persists local
/// JSON state records under `~/.local/state/tokenpulse/usage/`, and returns ordered records.
public final class UsageCoordinator: Sendable {
    public let stateStore: StateStore
    public let claudeCollector: ClaudeCodeCollector
    public let antigravityCollector: AntigravityCollector
    public let codexCollector: CodexCollector

    public init(
        stateStore: StateStore = StateStore(),
        claudeCollector: ClaudeCodeCollector = ClaudeCodeCollector(),
        antigravityCollector: AntigravityCollector = AntigravityCollector(),
        codexCollector: CodexCollector = CodexCollector()
    ) {
        self.stateStore = stateStore
        self.claudeCollector = claudeCollector
        self.antigravityCollector = antigravityCollector
        self.codexCollector = codexCollector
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

    /// Runs all 3 collectors concurrently off the main thread.
    public func refreshAll(force: Bool = false, limitsOnly: Bool = false, order: [String], allowClaudeKeychain: Bool = false) async -> [UsageRecord] {
        let claude = ClaudeCodeCollector(
            claudeDir: claudeCollector.claudeDir,
            homeDir: claudeCollector.homeDir,
            cacheDirectory: claudeCollector.cacheDirectory,
            allowKeychain: allowClaudeKeychain
        )
        let records = await withTaskGroup(of: UsageRecord.self) { group in
            group.addTask {
                claude.collect(force: force, limitsOnly: limitsOnly)
            }
            group.addTask { [antigravityCollector] in
                antigravityCollector.collect(force: force, limitsOnly: limitsOnly)
            }
            group.addTask { [codexCollector] in
                codexCollector.collect(force: force, limitsOnly: limitsOnly)
            }

            var collected: [UsageRecord] = []
            for await rec in group {
                stateStore.writeRecord(rec)
                collected.append(rec)
            }
            return collected
        }
        return Self.orderRecords(records, by: order)
    }

    public func refreshSingle(_ provider: ProviderID, force: Bool = true) async -> UsageRecord {
        let record: UsageRecord = await Task.detached(priority: .userInitiated) { [claudeCollector, antigravityCollector, codexCollector] in
            switch provider {
            case .claude:
                return claudeCollector.collect(force: force)
            case .agy:
                return antigravityCollector.collect(force: force)
            case .codex:
                return codexCollector.collect(force: force)
            }
        }.value
        stateStore.writeRecord(record)
        return record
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
