import Foundation

/// Collects xAI Grok usage:
/// - Live limits from the billing endpoint the Grok CLI reads for `/usage`, using `~/.grok/auth.json` (read-only)
/// - Local token & session stats from `~/.grok/sessions/<folder>/<session>/{summary,usage}.json`
public struct GrokCollector: Sendable {
    static let creditsURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    static let monthlyURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing")!
    /// A saved Grok sign-in lasts 30 days; past that only a new sign-in helps.
    static let refreshLifetime: TimeInterval = 30 * 24 * 3600

    public let grokHome: URL
    public let cacheDirectory: URL?
    private let fetch: HTTPFetch

    public init(
        grokHome: URL? = nil,
        cacheDirectory: URL? = nil,
        fetch: @escaping HTTPFetch = { ProcessRunner.httpGET(url: $0, headers: $1, timeout: 8) }
    ) {
        if let grokHome {
            self.grokHome = grokHome
        } else if let env = ProcessInfo.processInfo.environment["GROK_HOME"], !env.isEmpty {
            self.grokHome = URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
        } else {
            self.grokHome = PulsePaths.homeDirectory.appendingPathComponent(".grok", isDirectory: true)
        }
        self.cacheDirectory = cacheDirectory
        self.fetch = fetch
    }

    public func collect(force: Bool = false) -> UsageRecord {
        var record = UsageRecord(id: ProviderID.grok.rawValue, name: ProviderID.grok.displayName)
        scanSessions().apply(to: &record)

        let login = readLogin()
        let token = login["key"] as? String ?? ""
        // Keyed by account, so signing in as someone else never shows the previous limits.
        let user = (login["user_id"] as? String ?? "").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let flow = SavedSignInLimits(
            provider: .grok,
            cache: LimitsCache(providerId: user.isEmpty ? "grok" : "grok-\(user)", cacheDirectory: cacheDirectory)
        )
        guard !token.isEmpty else {
            flow.waitForAuth(&record)
            return record
        }

        record.accountName = login["email"] as? String ?? ""
        record.tierLabel = readPlan()

        let expires = (login["expires_at"] as? String).flatMap(PulseFormatting.parseISO8601)
        let lapsedFor = expires.map { Date().timeIntervalSince($0) } ?? -1
        if lapsedFor >= Self.refreshLifetime || (lapsedFor >= 0 && (login["refresh_token"] as? String ?? "").isEmpty) {
            record.ready = true
            record.usageStatusText = "Sign-in expired"
            record.authHelpText = ProviderID.grok.defaultAuthHelp
            return record
        }

        flow.apply(to: &record, tokenLapsed: lapsedFor >= 0, force: force) {
            let headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
            return askLimits(headers: headers)
        }
        return record
    }

    /// Accounts on unified billing can have a weekly window, a monthly quota, or both.
    private func askLimits(headers: [String: String]) -> SavedSignInLimits.Answer {
        var unified = false
        var hasPercent = false
        let credits = SavedSignInLimits.answer(from: fetch(Self.creditsURL, headers), provider: .grok) { json in
            let config = json["config"] as? [String: Any]
            unified = config?["isUnifiedBillingUser"] as? Bool ?? false
            hasPercent = Self.amount(config?["creditUsagePercent"]) != nil
            return Self.parseCredits(json).map { [$0] }
        }
        guard unified, case .limits(let windows) = credits else { return credits }

        let monthly = SavedSignInLimits.answer(from: fetch(Self.monthlyURL, headers), provider: .grok) { json in
            Self.parseMonthly(json).map { [$0] }
        }
        guard case .limits(let month) = monthly else { return credits }
        let weekly = hasPercent ? windows.filter { $0.title == "Weekly" } : []
        return .limits(weekly + month)
    }

    // MARK: - Parsing

    /// The service leaves out fields holding zero, so a missing percentage means nothing used yet.
    static func parseCredits(_ json: [String: Any]) -> LimitWindow? {
        guard let config = json["config"] as? [String: Any],
              let period = config["currentPeriod"] as? [String: Any],
              let end = (period["end"] as? String).flatMap(PulseFormatting.parseISO8601) else { return nil }
        let used = amount(config["creditUsagePercent"])
        if used == nil && (config["creditUsagePercent"] != nil || end <= Date()) { return nil }
        let isWeek = (period["type"] as? String ?? "").uppercased().contains("WEEK")
        return LimitWindow(label: isWeek ? "Weekly" : "Monthly", percent: (used ?? 0) / 100, resetsAt: PulseFormatting.iso8601Now(end))
    }

    static func parseMonthly(_ json: [String: Any]) -> LimitWindow? {
        guard let config = json["config"] as? [String: Any],
              let quota = amount(config["monthlyLimit"]), quota > 0 else { return nil }
        let end = (config["billingPeriodEnd"] as? String).flatMap(PulseFormatting.parseISO8601)
        return LimitWindow(
            label: "Monthly",
            percent: (amount(config["used"]) ?? 0) / quota,
            resetsAt: end.map { PulseFormatting.iso8601Now($0) } ?? ""
        )
    }

    /// A number, or a money object `{"val": n}` whose `val` is left out when zero.
    private static func amount(_ value: Any?) -> Double? {
        if let object = value as? [String: Any] { return object["val"] == nil ? 0 : JSONRead.number(object["val"]) }
        return JSONRead.number(value)
    }

    // MARK: - Local files

    /// `auth.json` holds one sign-in per issuer.
    private func readLogin() -> [String: Any] {
        let auth = JSONRead.object(grokHome.appendingPathComponent("auth.json")) ?? [:]
        let logins = auth.sorted { $0.key < $1.key }.compactMap { $0.value as? [String: Any] }
        return logins.first { !($0["key"] as? String ?? "").isEmpty } ?? [:]
    }

    private func readPlan() -> String {
        guard let payload = JSONRead.object(grokHome.appendingPathComponent("settings_cache.json"))?["payload"] as? String,
              let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let settings = json["settings"] as? [String: Any] else { return "" }
        return settings["subscription_tier_display"] as? String ?? ""
    }

    private func scanSessions() -> LocalStatsAccumulator {
        let stats = LocalStatsAccumulator()
        var seen = Set<Data>()
        for folder in JSONRead.subdirectories(of: grokHome.appendingPathComponent("sessions")) {
            for session in JSONRead.subdirectories(of: folder) {
                let id = session.lastPathComponent
                let summary = JSONRead.object(session.appendingPathComponent("summary.json")) ?? [:]
                let isSubagent = (summary["session_kind"] as? String ?? "").hasPrefix("subagent")
                if let day = Self.day(summary["last_active_at"]) {
                    stats.addPrompts(day: day, session: id, count: 0)
                }
                let turns = JSONRead.object(session.appendingPathComponent("usage.json"))?["turns"] as? [Any] ?? []
                for case let turn as [String: Any] in turns {
                    guard let day = Self.day(turn["endedAt"]) else { continue }
                    let usage = turn["modelUsage"] as? [String: Any] ?? [:]
                    // A fork repeats its source's turns, so an identical turn counts once.
                    if let key = try? JSONSerialization.data(withJSONObject: [turn["endedAt"] ?? "", usage], options: .sortedKeys),
                       !seen.insert(key).inserted { continue }
                    if !isSubagent { stats.addPrompts(day: day, session: id) }
                    for case let (model, bucket as [String: Any]) in usage {
                        let cached = JSONRead.tokens(bucket["cachedReadTokens"])
                        stats.addTokens(
                            day: day, session: id, model: model,
                            input: JSONRead.tokens(bucket["inputTokens"]) - cached,
                            output: JSONRead.tokens(bucket["outputTokens"]),
                            cacheRead: cached,
                            cacheWrite: JSONRead.tokens(bucket["cacheCreationTokens"])
                        )
                    }
                }
            }
        }
        return stats
    }

    private static func day(_ value: Any?) -> String? {
        PulseFormatting.parseTimestamp(value).map { PulseFormatting.localDateString($0) }
    }
}
