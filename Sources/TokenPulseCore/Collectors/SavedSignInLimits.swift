import Foundation

public typealias HTTPFetch = @Sendable (URL, [String: String]) -> HTTPJSONResponse

/// Limits flow shared by the providers whose CLI saves a short-lived access token (Grok and Kimi).
/// Token Pulse only reads that token: renewing it here could sign the CLI out.
struct SavedSignInLimits {
    enum Answer {
        case limits([LimitWindow])
        case refused
        case unreachable
        case unusable(String)
    }

    let provider: ProviderID
    let cache: LimitsCache

    func apply(to record: inout UsageRecord, tokenLapsed: Bool, force: Bool, ask: () -> Answer) {
        let (kept, fetchedAtMs, _) = cache.keptLimits()
        record.ready = true
        record.limits = kept
        record.limitsFetchedAt = fetchedAtMs

        if tokenLapsed {
            record.limitsStale = !kept.isEmpty
            record.usageStatusText = "Limits paused"
            record.authHelpText = "Open \(provider.displayName) to update the limits. You don't need to sign in again."
            return
        }
        if cache.isFresh(force: force) { return }

        switch ask() {
        case .limits(let limits):
            record.limits = limits
            record.limitsFetchedAt = cache.save(limits: limits)
        case .refused:
            cache.clear()
            record.limits = []
            record.limitsFetchedAt = 0
            record.usageStatusText = "Sign-in expired"
            record.authHelpText = provider.defaultAuthHelp
        case .unreachable:
            record.retryAdvised = true
            fail(&record, help: "Couldn't reach \(provider.displayName). Retrying shortly.")
        case .unusable(let help):
            fail(&record, help: help)
        }
    }

    func waitForAuth(_ record: inout UsageRecord) {
        record.ready = true
        record.usageStatusText = "Waiting for auth"
        record.authHelpText = provider.defaultAuthHelp
    }

    private func fail(_ record: inout UsageRecord, help: String) {
        record.limitsStale = !record.limits.isEmpty
        record.usageStatusText = record.limits.isEmpty ? "\(provider.displayName) limits unavailable" : ""
        record.authHelpText = help
    }

    static func answer(from response: HTTPJSONResponse, provider: ProviderID, parse: ([String: Any]) -> [LimitWindow]?) -> Answer {
        if response.transportError { return .unreachable }
        if response.statusCode == 401 || response.statusCode == 403 { return .refused }
        guard (200..<300).contains(response.statusCode) else {
            return .unusable("\(provider.displayName) usage service returned status \(response.statusCode).")
        }
        guard let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let limits = parse(json) else {
            return .unusable("\(provider.displayName) usage service answered without limits.")
        }
        return .limits(limits)
    }
}

enum JSONRead {
    static func object(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// A finite number, also when sent as a string. Booleans are not numbers.
    static func number(_ value: Any?) -> Double? {
        guard let value, !PulseFormatting.isJSONBoolean(value) else { return nil }
        let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    static func tokens(_ value: Any?) -> Int {
        guard let n = number(value), n > 0, n < 1e15 else { return 0 }
        return Int(n)
    }

    static func subdirectories(of url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.path < $1.path }
    }
}
