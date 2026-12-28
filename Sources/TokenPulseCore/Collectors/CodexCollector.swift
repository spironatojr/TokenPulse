import Foundation

/// Collects OpenAI Codex usage:
/// - Live rate limits via `codex -s read-only -a on-request app-server` JSON-RPC
///   (`initialize` -> `initialized` -> `account/rateLimits/read` -> fallback `account/read`),
///   with HTTP fallback to `https://chatgpt.com/backend-api/wham/usage` using `~/.codex/auth.json`
/// - Local token & session stats from `~/.codex/sessions/**/*.jsonl` and `archived_sessions/**/*.jsonl` (last 30 days).
public struct CodexCollector: Sendable {
    public static let whamUsageEndpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    public static let rolloutWindowDays: Double = 30

    public let codexHome: URL
    public let cacheDirectory: URL?

    public init(codexHome: URL? = nil, cacheDirectory: URL? = nil) {
        if let codexHome {
            self.codexHome = codexHome
        } else if let envDir = ProcessInfo.processInfo.environment["CODEX_HOME"], !envDir.isEmpty {
            self.codexHome = URL(fileURLWithPath: (envDir as NSString).expandingTildeInPath)
        } else {
            self.codexHome = PulsePaths.homeDirectory.appendingPathComponent(".codex", isDirectory: true)
        }
        self.cacheDirectory = cacheDirectory
    }

    public func collect(force: Bool = false, limitsOnly: Bool = false, probeLive: Bool = true) -> UsageRecord {
        var record = UsageRecord(
            id: ProviderID.codex.rawValue,
            name: ProviderID.codex.displayName,
            hasLocalStats: true,
            hasPromptStats: true
        )

        // 1. Local rollout scan
        let stats = scanLocalRollouts()
        stats.apply(to: &record)

        // 2. Auth metadata
        let auth = readAuthInfo()
        record.accountName = auth.email

        let cache = LimitsCache(providerId: "codex", cacheDirectory: cacheDirectory)
        let (fallback, fetchedAtMs, cachedPayload) = cache.keptLimits()

        let codexBin = ProcessRunner.findExecutable(named: "codex")
        let inUse = FileManager.default.fileExists(atPath: codexHome.path)
            || record.hasLocalStats
            || auth.hasCredentials
            || !fallback.isEmpty
            || codexBin != nil

        if !inUse {
            record.ready = false
            return record
        }

        if let cachedTier = cachedPayload?.tierLabel, !cachedTier.isEmpty {
            record.tierLabel = cachedTier
        }
        if let cachedCredits = cachedPayload?.resetCredits {
            record.resetCredits = cachedCredits
        }

        if !probeLive {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = !fallback.isEmpty && !cache.isYoungerThan(900)
            record.ready = record.hasLocalStats || !fallback.isEmpty || auth.hasCredentials
            return record
        }

        if auth.isAPIKeyOnly {
            record.limits = []
            record.tierLabel = "API Key"
            record.authHelpText = "Signed in with an API key, which has no plan limits."
            record.ready = true
            return record
        }

        if !auth.hasCredentials {
            cache.clear()
            record.tierLabel = ""
            record.accountName = ""
            record.limits = []
            record.limitsStale = false
            record.usageStatusText = "Waiting for auth"
            record.authHelpText = ProviderID.codex.defaultAuthHelp
            record.ready = true
            return record
        }

        if cache.isFresh(force: force, allowEmpty: true) {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = false
            record.ready = true
            return record
        }

        // Primary: Codex app-server RPC (primary live RPC)
        var probe: LiveProbeResult?
        if let bin = codexBin {
            probe = probeViaAppServerRPC(codexBinary: bin)
        }

        // Fallback: ChatGPT wham/usage endpoint when RPC unavailable or failed
        if (probe == nil || probe?.ok == false), !auth.accessToken.isEmpty {
            let httpProbe = probeViaWhamHTTP(accessToken: auth.accessToken, accountId: auth.accountId)
            if httpProbe.ok || probe == nil {
                probe = httpProbe
            }
        }

        if let probe, probe.ok {
            let tier = !probe.tierLabel.isEmpty ? probe.tierLabel : record.tierLabel
            let savedAt = cache.save(
                limits: probe.limits,
                tierLabel: tier,
                accountName: record.accountName,
                resetCredits: probe.resetCredits
            )
            record.tierLabel = tier
            record.limits = probe.limits
            record.resetCredits = probe.resetCredits
            record.limitsFetchedAt = savedAt
            record.limitsStale = false
            record.usageStatusText = ""
            record.authHelpText = ""
            record.ready = true
            return record
        }

        let failed = probe ?? LiveProbeResult(
            ok: false, limits: [], tierLabel: "", resetCredits: nil,
            statusText: "Codex limits unavailable",
            helpText: "codex not found in PATH",
            transportError: false
        )
        record.retryAdvised = failed.transportError
        if failed.statusText == "Sign-in expired" || failed.statusText == "Waiting for auth" {
            cache.clear()
            record.tierLabel = ""
            record.accountName = ""
            record.limits = []
            record.limitsStale = false
            record.usageStatusText = failed.statusText
            record.authHelpText = failed.helpText
            record.ready = true
            return record
        }
        if !fallback.isEmpty {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = true
            record.authHelpText = failed.helpText
            record.usageStatusText = failed.statusText == "Codex limits unavailable" ? "" : failed.statusText
        } else {
            record.usageStatusText = failed.statusText
            record.authHelpText = failed.helpText
        }
        record.ready = record.hasLocalStats || !fallback.isEmpty || auth.hasCredentials
        return record
    }

    // MARK: - Auth Inspection

    private struct AuthInfo {
        let hasCredentials: Bool
        let isAPIKeyOnly: Bool
        let accessToken: String
        let accountId: String
        let email: String
    }

    private func readAuthInfo() -> AuthInfo {
        if let envToken = ProcessInfo.processInfo.environment["CODEX_ACCESS_TOKEN"], !envToken.isEmpty {
            return AuthInfo(hasCredentials: true, isAPIKeyOnly: false, accessToken: envToken, accountId: "", email: "")
        }

        let authURL = codexHome.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // If config.toml sets keyring store, assume credentials might exist
            let configURL = codexHome.appendingPathComponent("config.toml")
            if let cfg = try? String(contentsOf: configURL, encoding: .utf8),
               cfg.contains("cli_auth_credentials_store") && !cfg.contains("\"file\"") {
                return AuthInfo(hasCredentials: true, isAPIKeyOnly: false, accessToken: "", accountId: "", email: "")
            }
            return AuthInfo(hasCredentials: false, isAPIKeyOnly: false, accessToken: "", accountId: "", email: "")
        }

        if let authMode = auth["auth_mode"] as? String {
            if authMode == "apikey" {
                return AuthInfo(hasCredentials: true, isAPIKeyOnly: true, accessToken: "", accountId: "", email: "")
            }
        } else if let apiKey = auth["OPENAI_API_KEY"] as? String, !apiKey.isEmpty, auth["tokens"] == nil {
            return AuthInfo(hasCredentials: true, isAPIKeyOnly: true, accessToken: "", accountId: "", email: "")
        }

        let tokens = (auth["tokens"] as? [String: Any]) ?? [:]
        let accessToken = (tokens["access_token"] as? String) ?? ""
        let accountId = (tokens["account_id"] as? String) ?? ""
        let idToken = tokens["id_token"] as? String
        let claims = PulseFormatting.decodeJWTClaims(idToken)
        let email = (claims["email"] as? String) ?? ""
        let hasCreds = !accessToken.isEmpty || !(tokens["refresh_token"] as? String ?? "").isEmpty || !auth.isEmpty
        return AuthInfo(
            hasCredentials: hasCreds,
            isAPIKeyOnly: false,
            accessToken: accessToken,
            accountId: accountId,
            email: email
        )
    }

    // MARK: - Live Probe 1: Codex App-Server JSON-RPC

    private struct LiveProbeResult {
        let ok: Bool
        let limits: [LimitWindow]
        let tierLabel: String
        let resetCredits: ResetCredits?
        let statusText: String
        let helpText: String
        let transportError: Bool
    }

    private func probeViaAppServerRPC(codexBinary: String) -> LiveProbeResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: codexBinary)
        proc.arguments = ["-s", "read-only", "-a", "on-request", "app-server"]

        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = codexHome.path
        env["PATH"] = ProcessRunner.defaultSearchPaths().joined(separator: ":")
        proc.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let stderrBox = LockedDataBox()
        stderrPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if !chunk.isEmpty { stderrBox.append(chunk) }
        }

        do {
            try proc.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: error.localizedDescription,
                transportError: false
            )
        }

        defer {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? stdinPipe.fileHandleForWriting.close()
            if proc.isRunning {
                proc.terminate()
                usleep(200_000)
                if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            }
        }

        let reader = LineBufferReader(fd: stdoutPipe.fileHandleForReading.fileDescriptor)

        func sendJSON(_ obj: [String: Any]) -> Bool {
            guard let data = try? JSONSerialization.data(withJSONObject: obj),
                  var line = String(data: data, encoding: .utf8) else { return false }
            line.append("\n")
            guard let outData = line.data(using: .utf8) else { return false }
            do {
                try stdinPipe.fileHandleForWriting.write(contentsOf: outData)
                return true
            } catch {
                return false
            }
        }

        func request(id: Int, method: String, params: [String: Any] = [:], timeout: TimeInterval = 8) -> [String: Any]? {
            guard sendJSON(["id": id, "method": method, "params": params]) else { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if let line = reader.readLine(until: deadline) {
                    if let d = line.data(using: .utf8),
                       let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                       (msg["id"] as? Int) == id {
                        return msg
                    }
                } else if !proc.isRunning {
                    return nil
                }
            }
            return nil
        }

        guard request(id: 1, method: "initialize", params: ["clientInfo": ["name": "tokenpulse", "version": "1"]], timeout: 8) != nil else {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "Codex app-server did not answer initialize",
                transportError: true
            )
        }
        _ = sendJSON(["method": "initialized", "params": [:]])

        guard let limitsMsg = request(id: 2, method: "account/rateLimits/read", timeout: 8) else {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "Codex app-server did not answer account/rateLimits/read",
                transportError: true
            )
        }

        if let error = limitsMsg["error"] as? [String: Any] {
            let msg = (error["message"] as? String) ?? ""
            if msg.lowercased().contains("auth") {
                return LiveProbeResult(
                    ok: false, limits: [], tierLabel: "", resetCredits: nil,
                    statusText: "Waiting for auth",
                    helpText: ProviderID.codex.defaultAuthHelp,
                    transportError: false
                )
            }
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: msg.isEmpty ? "Codex RPC error" : msg,
                transportError: false
            )
        }

        guard let rpcResult = limitsMsg["result"] as? [String: Any] else {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "Codex app-server answered without rate limits.",
                transportError: false
            )
        }

        var parsed = Self.parseAppServerResult(rpcResult)
        if parsed.tierLabel.isEmpty,
           let accountMsg = request(id: 3, method: "account/read", timeout: 2),
           let accResult = accountMsg["result"] as? [String: Any],
           let account = accResult["account"] as? [String: Any] {
            let rawPlan = (account["planType"] as? String) ?? (account["type"] as? String) ?? ""
            parsed.tierLabel = PulseFormatting.codexPlanName(rawPlan)
        }

        guard !parsed.limits.isEmpty || !parsed.tierLabel.isEmpty else {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "Codex app-server answered without rate limits.",
                transportError: false
            )
        }

        return LiveProbeResult(
            ok: true,
            limits: parsed.limits,
            tierLabel: parsed.tierLabel,
            resetCredits: parsed.resetCredits,
            statusText: "",
            helpText: "",
            transportError: false
        )
    }

    public static func parseAppServerResult(_ rpcResult: [String: Any]) -> (limits: [LimitWindow], tierLabel: String, resetCredits: ResetCredits?) {
        var buckets: [(id: String, bucket: [String: Any])] = []
        if let byId = rpcResult["rateLimitsByLimitId"] as? [String: Any] {
            for (key, value) in byId {
                if let dict = value as? [String: Any] {
                    buckets.append((key, dict))
                }
            }
            buckets.sort { ($0.id == "codex" ? 0 : 1) < ($1.id == "codex" ? 0 : 1) }
        }
        if buckets.isEmpty, let legacy = rpcResult["rateLimits"] as? [String: Any] {
            buckets.append(("codex", legacy))
        }

        var planRaw = ""
        for (_, b) in buckets {
            if let p = b["planType"] as? String, !p.isEmpty {
                planRaw = p
                break
            }
        }
        if planRaw.isEmpty, let legacy = rpcResult["rateLimits"] as? [String: Any], let p = legacy["planType"] as? String {
            planRaw = p
        }

        var limits: [LimitWindow] = []
        for (limitId, bucket) in buckets {
            let isGeneral = (limitId == "codex") || (buckets.count == 1 && (bucket["limitName"] as? String ?? "").isEmpty)
            let name = ((bucket["limitName"] as? String) ?? limitId).trimmingCharacters(in: .whitespacesAndNewlines)
            for winKey in ["primary", "secondary"] {
                guard let win = bucket[winKey] as? [String: Any],
                      let entry = parseCodexRPCWindow(win) else { continue }
                let title: String
                if isGeneral {
                    title = PulseFormatting.windowTitle(entry.label)
                } else {
                    let span = codexSpanTitle(minutes: entry.minutes)
                    title = span.isEmpty ? name : "\(name) \(span)"
                }
                limits.append(LimitWindow(label: entry.label, title: title, percent: entry.percent, resetsAt: entry.resetsAt))
            }
        }

        // Optional individual spend cap
        for (_, bucket) in buckets {
            if let indiv = bucket["individualLimit"] as? [String: Any], let spend = parseSpendLimit(indiv) {
                limits.append(spend)
                break
            }
        }

        // Optional reset credits
        var credits: ResetCredits?
        if let rc = rpcResult["rateLimitResetCredits"] as? [String: Any],
           let granted = rc["credits"] as? [[String: Any]] {
            let available = granted.filter { ($0["status"] as? String) == "available" }
            if !available.isEmpty {
                let expiries = available.compactMap { PulseFormatting.parseTimestamp($0["expiresAt"]) }
                let nextExp = expiries.min().map { PulseFormatting.iso8601Now($0) } ?? ""
                credits = ResetCredits(available: available.count, nextExpiresAt: nextExp)
            }
        }

        return (limits, PulseFormatting.codexPlanName(planRaw), credits)
    }

    private static func parseCodexRPCWindow(_ win: [String: Any]) -> (label: String, percent: Double, resetsAt: String, minutes: Int)? {
        guard let usedAny = win["usedPercent"], !PulseFormatting.isJSONBoolean(usedAny) else { return nil }
        let used: Double?
        if let d = usedAny as? Double { used = d }
        else if let i = usedAny as? Int { used = Double(i) }
        else if let s = usedAny as? String { used = Double(s) }
        else { used = nil }
        guard let u = used, u.isFinite else { return nil }

        let mins = intVal(win["windowDurationMins"])
        let label: String
        if mins == 10080 { label = "Weekly (7-day)" }
        else if mins > 0 && mins % 60 == 0 { label = "\(mins / 60)h window" }
        else if mins > 0 { label = "\(mins)m window" }
        else { label = "Limit" }

        let resetsAt = PulseFormatting.parseTimestamp(win["resetsAt"]).map { PulseFormatting.iso8601Now($0) } ?? ""
        return (label, max(0.0, min(1.0, u / 100.0)), resetsAt, mins)
    }

    private static func parseSpendLimit(_ snap: [String: Any]) -> LimitWindow? {
        let cap = doubleVal(snap["limit"])
        let used = doubleVal(snap["used"])
        let share: Double?
        if let cap, cap > 0, let used {
            share = used / cap
        } else if let rem = doubleVal(snap["remainingPercent"]) {
            share = 1.0 - rem / 100.0
        } else {
            share = nil
        }
        guard let s = share else { return nil }
        let resetsAt = PulseFormatting.parseTimestamp(snap["resetsAt"]).map { PulseFormatting.iso8601Now($0) } ?? ""
        return LimitWindow(label: "Spend limit", title: "Spend limit", percent: max(0.0, min(1.0, s)), resetsAt: resetsAt)
    }

    private static func codexSpanTitle(minutes: Int) -> String {
        if minutes >= 28 * 24 * 60 { return "Monthly" }
        if minutes >= 24 * 60 { return "Weekly" }
        if minutes > 0 { return "Session" }
        return ""
    }

    // MARK: - Live Probe 2: ChatGPT `wham/usage` Fallback

    private func probeViaWhamHTTP(accessToken: String, accountId: String) -> LiveProbeResult {
        var headers = [
            "Authorization": "Bearer \(accessToken)",
            "Accept": "application/json",
            "User-Agent": "codex-cli/1.0"
        ]
        if !accountId.isEmpty {
            headers["ChatGPT-Account-Id"] = accountId
        }
        let response = ProcessRunner.httpGET(url: Self.whamUsageEndpoint, headers: headers, timeout: 10)
        if response.transportError {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "Couldn't reach ChatGPT usage endpoint.",
                transportError: true
            )
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Sign-in expired",
                helpText: ProviderID.codex.defaultAuthHelp,
                transportError: false
            )
        }
        guard response.statusCode >= 200, response.statusCode < 300,
              let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
            return LiveProbeResult(
                ok: false, limits: [], tierLabel: "", resetCredits: nil,
                statusText: "Codex limits unavailable",
                helpText: "ChatGPT usage endpoint returned status \(response.statusCode).",
                transportError: false
            )
        }
        let parsed = Self.parseWhamUsagePayload(json)
        return LiveProbeResult(
            ok: !parsed.limits.isEmpty || !parsed.tierLabel.isEmpty,
            limits: parsed.limits,
            tierLabel: parsed.tierLabel,
            resetCredits: nil,
            statusText: "",
            helpText: "",
            transportError: false
        )
    }

    public static func parseWhamUsagePayload(_ json: [String: Any], now: Date = Date()) -> (limits: [LimitWindow], tierLabel: String) {
        let planRaw = (json["plan_type"] as? String) ?? ""
        let rateLimit = (json["rate_limit"] as? [String: Any]) ?? json
        var limits: [LimitWindow] = []

        func parseWindow(_ dict: [String: Any]?, defaultTitle: String) {
            guard let dict, let pctRaw = doubleVal(dict["used_percent"]) else { return }
            let pct = max(0.0, min(1.0, pctRaw / 100.0))
            let resetsAt: String
            if let resetTs = PulseFormatting.parseTimestamp(dict["reset_at"]) {
                resetsAt = PulseFormatting.iso8601Now(resetTs)
            } else if let after = doubleVal(dict["reset_after_seconds"]), after > 0 {
                resetsAt = PulseFormatting.iso8601Now(now.addingTimeInterval(after))
            } else {
                resetsAt = ""
            }
            limits.append(LimitWindow(label: defaultTitle, title: defaultTitle, percent: pct, resetsAt: resetsAt))
        }

        parseWindow(rateLimit["primary_window"] as? [String: Any], defaultTitle: "Session")
        parseWindow(rateLimit["secondary_window"] as? [String: Any], defaultTitle: "Weekly")
        return (limits, PulseFormatting.codexPlanName(planRaw))
    }

    // MARK: - Local Codex Rollout Scanner

    public func scanLocalRollouts(referenceDate: Date = Date()) -> LocalStatsAccumulator {
        let stats = LocalStatsAccumulator(referenceDate: referenceDate)
        let cutoff = referenceDate.addingTimeInterval(-Self.rolloutWindowDays * 86400)
        let roots = [
            codexHome.appendingPathComponent("sessions", isDirectory: true),
            codexHome.appendingPathComponent("archived_sessions", isDirectory: true)
        ]

        let fm = FileManager.default
        for root in roots {
            guard fm.fileExists(atPath: root.path),
                  let enumerator = fm.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                let mtime = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                if let mtime, mtime < cutoff { continue }
                scanRolloutFile(fileURL, fallbackDate: mtime, into: stats)
            }
        }
        return stats
    }

    private func scanRolloutFile(_ fileURL: URL, fallbackDate: Date?, into stats: LocalStatsAccumulator) {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        var provider = ""
        var seenMeta = false
        var currentModel = "codex"
        let sessionId = fileURL.deletingPathExtension().lastPathComponent
        var seenRecords = false
        var seenResponses: Set<String> = []
        var prevTotalKey = ""

        for rawLine in content.split(whereSeparator: \.isNewline) {
            if !rawLine.contains("session_meta")
                && !rawLine.contains("turn_context")
                && !rawLine.contains("token_usage_record")
                && !rawLine.contains("token_count")
                && !rawLine.contains("user_message") {
                continue
            }
            guard let data = rawLine.data(using: .utf8),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let type = (entry["type"] as? String) ?? ""
            if type == "session_meta" {
                if seenMeta { continue }
                seenMeta = true
                let payload = (entry["payload"] as? [String: Any]) ?? [:]
                provider = ((payload["model_provider"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !provider.isEmpty && provider != "openai" {
                    return // Non-OpenAI provider rollout (e.g., local Ollama)
                }
                continue
            }

            if type == "turn_context" {
                let payload = (entry["payload"] as? [String: Any]) ?? [:]
                if let m = (payload["model"] as? String) ?? (payload["model_slug"] as? String), !m.isEmpty {
                    currentModel = m
                }
                continue
            }

            let entryDate = PulseFormatting.parseTimestamp(entry["timestamp"]) ?? fallbackDate
            let day = entryDate.map { PulseFormatting.localDateString($0) }

            if type == "event_msg",
               let payload = entry["payload"] as? [String: Any],
               (payload["type"] as? String) == "user_message" {
                stats.addPrompts(day: day, session: sessionId, count: 1)
                continue
            }

            let usage: [String: Any]?
            if type == "token_usage_record" {
                seenRecords = true
                let payload = (entry["payload"] as? [String: Any]) ?? [:]
                let respId = (payload["response_id"] as? String) ?? ""
                let threadUsage = (payload["thread_token_usage"] as? [String: Any]) ?? [:]
                let dedup = "\(respId)|\(Self.intVal(threadUsage["input_tokens"]))|\(Self.intVal(threadUsage["output_tokens"]))"
                if !seenResponses.insert(dedup).inserted { continue }
                usage = payload["usage"] as? [String: Any]
            } else {
                var payload = (entry["payload"] as? [String: Any]) ?? entry
                if type == "response_item", let nested = payload["payload"] as? [String: Any] {
                    payload = nested
                }
                guard (payload["type"] as? String) == "token_count", !seenRecords else { continue }
                let info = (payload["info"] as? [String: Any]) ?? [:]
                if let total = info["total_token_usage"] as? [String: Any], !total.isEmpty {
                    let key = "\(Self.intVal(total["input_tokens"]))|\(Self.intVal(total["output_tokens"]))|\(Self.intVal(total["cached_input_tokens"]))"
                    if key == prevTotalKey { continue }
                    prevTotalKey = key
                }
                usage = info["last_token_usage"] as? [String: Any]
            }

            guard let usage else { continue }
            let cacheRead = Self.intVal(usage["cached_input_tokens"])
            let cacheWrite = Self.intVal(usage["cache_write_input_tokens"])
            let rawInput = Self.intVal(usage["input_tokens"])
            let inputTokens = max(0, rawInput - cacheRead - cacheWrite)
            let outputTokens = Self.intVal(usage["output_tokens"])
            guard inputTokens + outputTokens + cacheRead + cacheWrite > 0 else { continue }

            stats.addTokens(
                day: day,
                session: sessionId,
                model: currentModel,
                input: inputTokens,
                output: outputTokens,
                cacheRead: cacheRead,
                cacheWrite: cacheWrite
            )
        }
    }

    private static func intVal(_ val: Any?) -> Int {
        if let i = val as? Int { return max(0, i) }
        if let d = val as? Double, d.isFinite { return max(0, Int(d)) }
        if let s = val as? String, let i = Int(s) { return max(0, i) }
        return 0
    }

    private static func doubleVal(_ val: Any?) -> Double? {
        guard let val, !PulseFormatting.isJSONBoolean(val) else { return nil }
        if let d = val as? Double, d.isFinite { return d }
        if let i = val as? Int { return Double(i) }
        if let s = val as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }
}

/// Non-blocking POSIX `poll()` line reader for JSON-RPC stdout (non-blocking poll loop).
private final class LineBufferReader {
    private let fd: Int32
    private var buffer = Data()

    init(fd: Int32) {
        self.fd = fd
    }

    func readLine(until deadline: Date) -> String? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nl)
                buffer.removeSubrange(buffer.startIndex...nl)
                return String(data: lineData, encoding: .utf8)
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let timeoutMs = Int32(min(250.0, max(10.0, remaining * 1000.0)))
            let ready = poll(&pfd, 1, timeoutMs)
            if ready < 0 { return nil }
            if ready == 0 { continue }

            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}
