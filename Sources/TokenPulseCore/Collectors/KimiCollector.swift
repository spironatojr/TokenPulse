import Foundation

/// Collects Kimi Code usage:
/// - Live limits from the `/usages` endpoint the Kimi CLI reads, using `~/.kimi-code/credentials/` (read-only)
/// - Local token & prompt stats from `~/.kimi-code/sessions/*/*/agents/*/wire.jsonl` (last 30 days)
public struct KimiCollector: Sendable {
    static let defaultCredentialFile = "kimi-code.json"
    /// Kimi names the file of a kimi.ai sign-in after a hash of that region's service addresses.
    static let globalCredentialFile = "kimi-code-env-0e4f99c69cc27850.json"
    static let defaultUsageURL = URL(string: "https://api.kimi.com/coding/v1/usages")!
    static let globalUsageURL = URL(string: "https://api.kimi.ai/coding/v1/usages")!
    static let sessionWindowDays: Double = 30

    public let kimiHome: URL
    public let cacheDirectory: URL?
    private let fetch: HTTPFetch

    public init(
        kimiHome: URL? = nil,
        cacheDirectory: URL? = nil,
        fetch: @escaping HTTPFetch = { ProcessRunner.httpGET(url: $0, headers: $1, timeout: 10) }
    ) {
        if let kimiHome {
            self.kimiHome = kimiHome
        } else if let env = ProcessInfo.processInfo.environment["KIMI_CODE_HOME"], !env.isEmpty {
            self.kimiHome = URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
        } else {
            self.kimiHome = PulsePaths.homeDirectory.appendingPathComponent(".kimi-code", isDirectory: true)
        }
        self.cacheDirectory = cacheDirectory
        self.fetch = fetch
    }

    public func collect(force: Bool = false) -> UsageRecord {
        var record = UsageRecord(id: ProviderID.kimi.rawValue, name: ProviderID.kimi.displayName)
        scanSessions().apply(to: &record)

        guard let (credential, url) = readCredential() else {
            let flow = SavedSignInLimits(provider: .kimi, cache: LimitsCache(providerId: "kimi", cacheDirectory: cacheDirectory))
            flow.cache.clear()
            flow.waitForAuth(&record)
            return record
        }
        let token = credential["access_token"] as? String ?? ""
        let claims = PulseFormatting.decodeJWTClaims(token)
        let user = ((claims["user_id"] ?? claims["sub"]) as? String ?? "").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let flow = SavedSignInLimits(
            provider: .kimi,
            cache: LimitsCache(providerId: user.isEmpty ? "kimi" : "kimi-\(user)", cacheDirectory: cacheDirectory)
        )
        let expiresAt = JSONRead.number(credential["expires_at"]) ?? 0
        let lapsed = expiresAt > 0 && expiresAt <= Date().timeIntervalSince1970
        flow.apply(to: &record, tokenLapsed: lapsed, force: force) {
            let headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
            return SavedSignInLimits.answer(from: fetch(url, headers), provider: .kimi, parse: Self.parseUsages)
        }
        return record
    }

    /// Someone who switched regions can have both files; the CLI's config then names the one in use.
    private func readCredential() -> (credential: [String: Any], url: URL)? {
        func load(_ file: String) -> [String: Any]? {
            guard let json = JSONRead.object(kimiHome.appendingPathComponent("credentials/\(file)")),
                  !(json["access_token"] as? String ?? "").isEmpty else { return nil }
            return json
        }
        let regular = load(Self.defaultCredentialFile).map { ($0, Self.defaultUsageURL) }
        let global = load(Self.globalCredentialFile).map { ($0, Self.globalUsageURL) }
        guard regular != nil, global != nil else { return regular ?? global }
        let config = (try? String(contentsOf: kimiHome.appendingPathComponent("config.toml"), encoding: .utf8)) ?? ""
        return config.contains("https://auth.kimi.ai") ? global : regular
    }

    // MARK: - Parsing

    /// Returns nil when the answer has none of the known quota shapes.
    static func parseUsages(_ json: [String: Any]) -> [LimitWindow]? {
        if let usages = json["usages"] as? [String: Any] {
            let windows = [("limit_5h", "Session"), ("limit_7d", "Weekly"), ("limit_month_total", "Monthly"), ("limit_month_code", "Code Monthly")]
            return windows.compactMap { key, title in
                guard let detail = usages[key] as? [String: Any], let ratio = JSONRead.number(detail["used_ratio"]) else { return nil }
                return LimitWindow(label: title, title: title, percent: ratio, resetsAt: resetsAt(detail))
            }
        }
        guard json["usage"] != nil || json["limits"] != nil else { return nil }
        var limits: [LimitWindow] = []
        if let usage = json["usage"] as? [String: Any], let window = countedWindow(usage, title: "Weekly") {
            limits.append(window)
        }
        for case let entry as [String: Any] in json["limits"] as? [Any] ?? [] {
            let detail = entry["detail"] as? [String: Any] ?? entry
            let title = windowTitle(entry["window"] as? [String: Any] ?? entry)
            if let window = countedWindow(detail, title: title) { limits.append(window) }
        }
        return limits
    }

    private static func countedWindow(_ detail: [String: Any], title: String) -> LimitWindow? {
        guard let limit = JSONRead.number(detail["limit"]), limit > 0,
              let used = JSONRead.number(detail["used"]) ?? JSONRead.number(detail["remaining"]).map({ limit - $0 }) else { return nil }
        return LimitWindow(label: title, title: title, percent: used / limit, resetsAt: resetsAt(detail))
    }

    private static func windowTitle(_ window: [String: Any]) -> String {
        let duration = JSONRead.number(window["duration"]) ?? 0
        let unit = (window["timeUnit"] as? String ?? "").uppercased()
        let hours = unit.contains("DAY") ? duration * 24 : unit.contains("HOUR") ? duration : duration / 60
        if hours <= 0 { return "Limit" }
        if hours < 24 { return "Session" }
        return hours <= 7 * 24 ? "Weekly" : "Monthly"
    }

    private static func resetsAt(_ detail: [String: Any]) -> String {
        for key in ["reset_at", "resetAt", "reset_time", "resetTime"] {
            if let date = PulseFormatting.parseTimestamp(detail[key]) { return PulseFormatting.iso8601Now(date) }
        }
        return ""
    }

    // MARK: - Local sessions

    /// Kimi Code can also run other providers' models ("openai/gpt-5"); those are not Kimi usage.
    private static func kimiModel(_ alias: String) -> String? {
        if alias.hasPrefix("kimi-code/") { return String(alias.dropFirst("kimi-code/".count)) }
        return alias.isEmpty || alias.contains("/") ? nil : alias
    }

    private func scanSessions() -> LocalStatsAccumulator {
        let stats = LocalStatsAccumulator()
        var seen = Set<String>()
        let cutoff = Date().addingTimeInterval(-Self.sessionWindowDays * 86400)
        let markers = ["\"usage.record\"", "\"turn.prompt\"", "\"turn.steer\""].map { Data($0.utf8) }

        for workspace in JSONRead.subdirectories(of: kimiHome.appendingPathComponent("sessions")) {
            for session in JSONRead.subdirectories(of: workspace) {
                for agent in JSONRead.subdirectories(of: session.appendingPathComponent("agents")) {
                    let file = agent.appendingPathComponent("wire.jsonl")
                    guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                          modified >= cutoff,
                          let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
                    for line in data.split(separator: 0x0A) where markers.contains(where: { line.range(of: $0) != nil }) {
                        guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                              let time = JSONRead.number(row["time"]) else { continue }
                        count(row, time: time, session: session.lastPathComponent, stats: stats, seen: &seen)
                    }
                }
            }
        }
        return stats
    }

    /// A fork copies its source's rows as they were, so each identical row counts once.
    private func count(_ row: [String: Any], time: Double, session: String, stats: LocalStatsAccumulator, seen: inout Set<String>) {
        let day = PulseFormatting.localDateString(Date(timeIntervalSince1970: time / 1000))
        let agent = row["agentId"] as? String ?? ""
        switch row["type"] as? String {
        case "usage.record":
            let alias = row["model"] as? String ?? ""
            let usage = row["usage"] as? [String: Any] ?? [:]
            let counts = ["inputOther", "output", "inputCacheRead", "inputCacheCreation"].map { JSONRead.tokens(usage[$0]) }
            guard let model = Self.kimiModel(alias), seen.insert("u|\(agent)|\(time)|\(alias)|\(counts)").inserted else { return }
            stats.addTokens(day: day, session: session, model: model, input: counts[0], output: counts[1], cacheRead: counts[2], cacheWrite: counts[3])
        case "turn.prompt", "turn.steer":
            let origin = row["origin"] as? [String: Any] ?? [:]
            let kind = origin["kind"] as? String ?? ""
            let typed = kind == "user" || (["skill_activation", "plugin_command"].contains(kind) && origin["trigger"] as? String == "user-slash")
            let id = (row["promptId"] ?? row["messageId"]) as? String ?? "\(agent)|\(time)"
            guard typed, seen.insert("p|\(id)").inserted else { return }
            stats.addPrompts(day: day, session: session)
        default:
            return
        }
    }
}
