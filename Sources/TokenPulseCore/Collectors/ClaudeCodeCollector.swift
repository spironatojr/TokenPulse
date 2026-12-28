import Foundation
import Darwin

/// Collects Claude Code rate limits and local transcript statistics (`~/.claude/projects/**/*.jsonl`,
/// `stats-cache.json`, `history.jsonl`).
///
/// Limits strategy (100% zero Keychain popups on macOS):
/// 1. If `~/.claude/.credentials.json` or `CLAUDE_CODE_OAUTH_TOKEN` exists, probes Anthropic OAuth usage endpoint.
/// 2. Otherwise (standard macOS where Claude Code stores credentials in Keychain), queries the official
///    `claude` CLI directly via an isolated PTY (`/usage`) + `claude auth status`, so Claude Code uses
///    its own authorized login with zero macOS password prompts.
public struct ClaudeCodeCollector: Sendable {
    public static let usageEndpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let currentEnoughSeconds: TimeInterval = 900

    private static let localCommands: Set<String> = [
        "add-dir", "advisor", "agents", "allowed-tools", "android", "app", "artifacts", "autocompact",
        "autofix-pr", "auto-mode-setup", "background", "bashes", "bg", "branch", "break-reminder",
        "breaks", "brief", "btw", "bug", "cd", "checkpoint", "clear", "cloud-plugins", "color",
        "compact", "config", "context", "copy", "cost", "daemon", "design-consent", "design-login",
        "design-revoke", "desktop", "diff", "downtime", "effort", "exit", "export", "extra-usage",
        "fast", "feedback", "focus", "fork", "goal", "heapdump", "help", "hooks", "ide", "import",
        "install", "install-github-app", "install-slack-app", "ios", "list-agents", "login", "logout",
        "loops", "marketplace", "mcp", "memory", "memory-pause", "mobile", "model", "name", "new",
        "output-style", "passes", "pause-memory", "peers", "permissions", "plan", "plugin", "plugins",
        "powerup", "privacy-settings", "pro-trial-expired", "quit", "radio", "rate-limit-options",
        "rc", "recap", "reload-plugins", "reload-skills", "remote", "remote-control", "remote-env",
        "rename", "reset", "restart", "resume", "rewind", "scroll-speed", "session", "settings",
        "setup-bedrock", "setup-vertex", "skill-doctor", "skills", "stats", "status", "stickers",
        "stop", "subtask", "tasks", "teleport", "terminal-setup", "theme", "toggle-memory", "tp",
        "tui", "ultraplan", "ultrareview", "undo", "update", "upgrade", "usage", "usage-credits",
        "version", "voice", "web-setup", "wellbeing", "workflow-launch-exec", "workflows"
    ]

    public let claudeDir: URL
    public let homeDir: URL
    public let cacheDirectory: URL?
    public let allowKeychain: Bool

    public init(
        claudeDir: URL? = nil,
        homeDir: URL? = nil,
        cacheDirectory: URL? = nil,
        allowKeychain: Bool = true
    ) {
        let home = homeDir ?? PulsePaths.homeDirectory
        self.homeDir = home
        if let claudeDir {
            self.claudeDir = claudeDir
        } else if let envDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !envDir.isEmpty {
            self.claudeDir = URL(fileURLWithPath: (envDir as NSString).expandingTildeInPath)
        } else {
            self.claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
        }
        self.cacheDirectory = cacheDirectory
        self.allowKeychain = allowKeychain
    }

    public func collect(force: Bool = false, limitsOnly: Bool = false, probeNetwork: Bool = true) -> UsageRecord {
        var record = UsageRecord(
            id: ProviderID.claude.rawValue,
            name: ProviderID.claude.displayName,
            hasLocalStats: true,
            hasPromptStats: true
        )

        // 1. Local token & prompt scan
        let stats = scanLocalStats()
        stats.apply(to: &record)

        // 2. Credentials & profile
        let login = readOAuthLogin()
        var profile = readProfileInfo()
        let cache = LimitsCache(providerId: "claude", cacheDirectory: cacheDirectory)
        let (fallback, fetchedAtMs, cachedPayload) = cache.keptLimits()

        let claudeBin = ProcessRunner.findExecutable(named: "claude")

        // Check `claude auth status` whenever forcing refresh, cache isn't fresh, or tier/email is missing
        var cliAuth = CLIAuthStatus(known: false, loggedIn: false, tier: "", email: "")
        let shouldCheckAuthStatus = probeNetwork
            && claudeBin != nil
            && (force || !cache.isFresh(force: false) || profile.tier.isEmpty || profile.email.isEmpty)
        if shouldCheckAuthStatus, let bin = claudeBin {
            cliAuth = readCLIAuthStatus(claudeBinary: bin)
            if profile.tier.isEmpty { profile.tier = cliAuth.tier }
            if profile.email.isEmpty { profile.email = cliAuth.email }
        }

        let resolvedPlan: String = {
            if profile.tier.range(of: #"max_(\d+x)"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return PulseFormatting.claudePlanLabel(tier: profile.tier, subscription: login.subscription)
            }
            if !login.plan.isEmpty { return login.plan }
            return PulseFormatting.claudePlanLabel(tier: profile.tier, subscription: login.subscription)
        }()

        record.tierLabel = resolvedPlan
        record.accountName = profile.email

        // 3. Rate limits (live probe + cache reuse)
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let inUse = FileManager.default.fileExists(atPath: claudeDir.path)
            || FileManager.default.fileExists(atPath: profileURL().path)
            || record.hasLocalStats
            || !login.accessToken.isEmpty
            || !fallback.isEmpty
            || claudeBin != nil

        if !inUse {
            record.ready = false
            return record
        }

        if record.tierLabel.isEmpty, let cachedTier = cachedPayload?.tierLabel, !cachedTier.isEmpty {
            record.tierLabel = cachedTier
        }
        if record.accountName.isEmpty, let cachedEmail = cachedPayload?.accountName, !cachedEmail.isEmpty {
            record.accountName = cachedEmail
        }

        if !probeNetwork {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = !fallback.isEmpty && !cache.isYoungerThan(Self.currentEnoughSeconds)
            record.ready = record.hasLocalStats || !record.limits.isEmpty || !record.tierLabel.isEmpty
            return record
        }

        // Explicitly signed out according to `claude auth status` (and no OAuth token override)
        if cliAuth.known && !cliAuth.loggedIn && login.accessToken.isEmpty {
            cache.clear()
            record.tierLabel = ""
            record.accountName = ""
            record.limits = []
            record.limitsStale = false
            record.usageStatusText = "Waiting for auth"
            record.authHelpText = ProviderID.claude.defaultAuthHelp
            record.ready = true
            return record
        }

        if cache.isFresh(force: force) {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = false
            record.ready = true
            return record
        }

        // Strategy A: Direct OAuth API if a full-scope token is present in .credentials.json
        var probe: ProbeResult?
        if !login.accessToken.isEmpty && !(login.expiresAtMs > 0 && login.expiresAtMs <= nowMs) {
            let httpProbe = probeLimits(accessToken: login.accessToken)
            if httpProbe.ok {
                probe = httpProbe
            }
        }

        // Strategy B (macOS zero-Keychain primary): Query official `claude` CLI `/usage` in an isolated PTY
        if probe == nil, let bin = claudeBin {
            let cliProbe = probeViaClaudeCLI(claudeBinary: bin)
            if cliProbe.ok {
                probe = cliProbe
            } else if probe == nil {
                probe = cliProbe
            }
        }

        if let probe, probe.ok {
            let savedAt = cache.save(limits: probe.limits, tierLabel: record.tierLabel, accountName: record.accountName)
            record.limits = probe.limits
            record.limitsFetchedAt = savedAt
            record.limitsStale = false
            record.usageStatusText = ""
            record.authHelpText = ""
            record.ready = true
            return record
        }

        let failed = probe ?? ProbeResult(
            ok: false, limits: [], rateLimited: false, refused: false, transportError: false,
            helpText: ProviderID.claude.defaultAuthHelp
        )
        record.retryAdvised = failed.transportError
        if failed.refused {
            cache.clear()
            record.tierLabel = ""
            record.accountName = ""
            record.limits = []
            record.limitsStale = false
            record.usageStatusText = "Sign-in expired"
            record.authHelpText = failed.helpText
            record.ready = true
            return record
        }
        if !fallback.isEmpty {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.authHelpText = failed.helpText
            let stillFreshEnough = failed.rateLimited && cache.isYoungerThan(Self.currentEnoughSeconds)
            record.limitsStale = !stillFreshEnough
        } else {
            record.usageStatusText = "Claude limits unavailable"
            record.authHelpText = failed.helpText
        }
        record.ready = record.hasLocalStats || !record.limits.isEmpty || !record.tierLabel.isEmpty
        return record
    }

    // MARK: - Credentials & Profile

    private struct OAuthLogin {
        let accessToken: String
        let expiresAtMs: Double
        let refreshExpiresAtMs: Double
        let subscription: String
        let plan: String
    }

    private func readOAuthLogin() -> OAuthLogin {
        var candidates: [[String: Any]] = []

        // 1. Saved long-lived token from `claude setup-token` (0600 local file, zero Keychain popups!)
        let savedToken = PulsePaths.loadClaudeToken()
        if !savedToken.isEmpty {
            if let data = savedToken.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let nested = obj["claudeAiOauth"] as? [String: Any] {
                    candidates.append(nested)
                } else {
                    candidates.append(obj)
                }
            } else {
                candidates.append(["accessToken": savedToken])
            }
        }

        if let envToken = ProcessInfo.processInfo.environment["CLAUDE_CODE_OAUTH_TOKEN"], !envToken.isEmpty {
            if let data = envToken.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let nested = obj["claudeAiOauth"] as? [String: Any] {
                    candidates.append(nested)
                } else {
                    candidates.append(obj)
                }
            } else {
                candidates.append(["accessToken": envToken])
            }
        }

        let credFile = claudeDir.appendingPathComponent(".credentials.json")
        if let data = try? Data(contentsOf: credFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let nested = obj["claudeAiOauth"] as? [String: Any] {
            candidates.append(nested)
        }

        guard let best = candidates.max(by: { numericDouble($0["expiresAt"]) < numericDouble($1["expiresAt"]) }) else {
            return OAuthLogin(accessToken: "", expiresAtMs: 0, refreshExpiresAtMs: 0, subscription: "", plan: "")
        }

        let token = (best["accessToken"] as? String) ?? ""
        let expiresAt = numericDouble(best["expiresAt"])
        let refreshExpiresAt = numericDouble(best["refreshTokenExpiresAt"])
        let subscription = (best["subscriptionType"] as? String) ?? ""
        let tier = (best["rateLimitTier"] as? String) ?? ""
        let plan = PulseFormatting.claudePlanLabel(tier: tier, subscription: subscription)
        return OAuthLogin(
            accessToken: token,
            expiresAtMs: expiresAt,
            refreshExpiresAtMs: refreshExpiresAt,
            subscription: subscription,
            plan: plan
        )
    }

    private func profileURL() -> URL {
        let legacy = claudeDir.appendingPathComponent(".config.json")
        if FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }
        let defaultClaude = homeDir.appendingPathComponent(".claude").standardizedFileURL
        if claudeDir.standardizedFileURL == defaultClaude {
            return homeDir.appendingPathComponent(".claude.json")
        }
        return claudeDir.appendingPathComponent(".claude.json")
    }

    private func readProfileInfo() -> (tier: String, email: String) {
        guard let data = try? Data(contentsOf: profileURL()),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = obj["oauthAccount"] as? [String: Any] else {
            return ("", "")
        }
        let tier = (account["userRateLimitTier"] as? String)
            ?? (account["organizationRateLimitTier"] as? String)
            ?? ""
        let email = (account["emailAddress"] as? String) ?? ""
        return (tier, email)
    }

    // MARK: - OAuth Usage Endpoint

    private struct ProbeResult {
        let ok: Bool
        let limits: [LimitWindow]
        let rateLimited: Bool
        let refused: Bool
        let transportError: Bool
        let helpText: String
    }

    private func probeLimits(accessToken: String) -> ProbeResult {
        let response = ProcessRunner.httpGET(
            url: Self.usageEndpoint,
            headers: [
                "Authorization": "Bearer \(accessToken)",
                "anthropic-beta": "oauth-2025-04-20",
                "Accept": "application/json",
                "User-Agent": "claude-code/2.1.0"
            ],
            timeout: 10
        )

        if response.transportError {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: false, transportError: true,
                helpText: "Couldn't reach Anthropic's usage endpoint. Retrying shortly. Local Claude Code stats are still shown."
            )
        }

        if response.statusCode == 429 {
            let retryAfter = response.headers["retry-after"] ?? ""
            let suffix = retryAfter.isEmpty ? "" : " (retry after \(retryAfter)s)"
            return ProbeResult(
                ok: false, limits: [], rateLimited: true, refused: false, transportError: false,
                helpText: "Anthropic's usage endpoint is rate limiting checks right now\(suffix). Local Claude Code stats are still shown."
            )
        }

        if response.statusCode == 401 || response.statusCode == 403 {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: true, transportError: false,
                helpText: "Anthropic refused Claude Code's sign-in. Start Claude Code, or run `claude auth login`, to sign in again."
            )
        }

        if response.statusCode < 200 || response.statusCode >= 300 {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: false, transportError: false,
                helpText: "Anthropic's usage endpoint returned status \(response.statusCode). Local Claude Code stats are still shown."
            )
        }

        guard let payload = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: false, transportError: false,
                helpText: "Anthropic's usage endpoint returned an invalid answer. Local Claude Code stats are still shown."
            )
        }

        let limits = Self.parseUsagePayload(payload)
        if limits.isEmpty {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: false, transportError: false,
                helpText: "Anthropic's usage endpoint returned no limits. Local Claude Code stats are still shown."
            )
        }

        return ProbeResult(ok: true, limits: limits, rateLimited: false, refused: false, transportError: false, helpText: "")
    }

    // MARK: - Zero-Keychain Official Claude CLI Probe (`claude auth status` + PTY `/usage`)

    public struct CLIAuthStatus: Sendable, Equatable {
        public let known: Bool
        public let loggedIn: Bool
        public let tier: String
        public let email: String
    }

    public static func parseCLIAuthStatus(_ raw: String) -> CLIAuthStatus {
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}") else {
            return CLIAuthStatus(known: false, loggedIn: false, tier: "", email: "")
        }
        let jsonStr = String(raw[start...end])
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CLIAuthStatus(known: false, loggedIn: false, tier: "", email: "")
        }
        let loggedIn = (obj["loggedIn"] as? Bool) ?? false
        let tier = (obj["planTier"] as? String) ?? (obj["subscriptionType"] as? String) ?? ""
        let email = (obj["email"] as? String) ?? ""
        return CLIAuthStatus(known: true, loggedIn: loggedIn, tier: tier, email: email)
    }

    private func readCLIAuthStatus(claudeBinary: String) -> CLIAuthStatus {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ProcessRunner.defaultSearchPaths().joined(separator: ":")
        let defaultClaudeDir = PulsePaths.homeDirectory.appendingPathComponent(".claude", isDirectory: true).standardizedFileURL.path
        if claudeDir.standardizedFileURL.path != defaultClaudeDir {
            env["CLAUDE_CONFIG_DIR"] = claudeDir.path
        }
        let res = ProcessRunner.run(executable: claudeBinary, arguments: ["auth", "status"], environment: env, timeout: 5)
        let combined = res.stdout.isEmpty ? res.stderr : res.stdout
        return Self.parseCLIAuthStatus(combined)
    }

    private func readTrustedProjectDirectory() -> String {
        if let data = try? Data(contentsOf: profileURL()),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let projects = obj["projects"] as? [String: Any] {
            for (path, metaAny) in projects {
                guard let meta = metaAny as? [String: Any],
                      (meta["hasTrustDialogAccepted"] as? Bool) == true else { continue }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                    return path
                }
            }
        }
        let fallback = homeDir.appendingPathComponent("Projects").path
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: fallback, isDirectory: &isDir), isDir.boolValue {
            return fallback
        }
        return homeDir.path
    }

    private func probeViaClaudeCLI(claudeBinary: String) -> ProbeResult {
        // Use macOS built-in `/usr/bin/expect` so the child gets a full controlling PTY (setsid + TIOCSCTTY)
        // and Claude Code uses its own authorized macOS Keychain login with zero password prompts.
        let expectScript = #"""
log_user 1
catch { cd $env(TP_CLAUDE_CWD) }
set timeout 8
spawn -noecho $env(TP_CLAUDE_BIN)
expect {
    -re {No, exit.*Yes, I trust} { send "\x1b\[B\r"; exp_continue }
    -re {Yes, I trust} { send "\r"; exp_continue }
    -re {Claude Code v|Try "} { after 800 }
    timeout {}
}
send "/usage\r"
set timeout 10
expect {
    -re {Current week \(all models\).*Resets} { after 600 }
    -re {Current week.*Resets} { after 600 }
    timeout {}
}
send "\x1b"
after 120
send "\x03"
after 120
send "\x03"
catch { close }
catch { wait }
"""#

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ProcessRunner.defaultSearchPaths().joined(separator: ":")
        env["TERM"] = "xterm-256color"
        env["HOME"] = homeDir.path
        env["TP_CLAUDE_BIN"] = claudeBinary
        env["TP_CLAUDE_CWD"] = readTrustedProjectDirectory()
        // Prevent any stale invalid token env from interfering with Claude's own login
        env.removeValue(forKey: "CLAUDE_CODE_OAUTH_TOKEN")

        let res = ProcessRunner.run(
            executable: "/usr/bin/expect",
            arguments: ["-c", expectScript],
            environment: env,
            timeout: 22
        )

        let cleanOutput = Self.stripANSI(res.stdout + "\n" + res.stderr)
        let lowerOutput = cleanOutput.lowercased()

        if ["not logged in", "select login method", "please run /login", "sign in to claude", "let's get started"]
            .contains(where: { lowerOutput.contains($0) }) {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: true, transportError: false,
                helpText: ProviderID.claude.defaultAuthHelp
            )
        }

        let limits = Self.parseCLIUsageOutput(cleanOutput)
        if limits.isEmpty {
            return ProbeResult(
                ok: false, limits: [], rateLimited: false, refused: false, transportError: res.timedOut,
                helpText: "Couldn't read live quotas from `claude /usage`. Local Claude Code stats are still shown."
            )
        }
        return ProbeResult(ok: true, limits: limits, rateLimited: false, refused: false, transportError: false, helpText: "")
    }

    public static func stripANSI(_ raw: String) -> String {
        var s = raw
        // Strip OSC sequences (ESC ] ... BEL or ST)
        s = s.replacingOccurrences(of: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#, with: " ", options: .regularExpression)
        // Replace CSI sequences with a space so adjacent screen columns don't glue together (e.g., `2x` + `0% used`)
        s = s.replacingOccurrences(of: #"\x1B\[[0-9;?><=!]*[ -/]*[@-~]"#, with: " ", options: .regularExpression)
        // Strip remaining 2-byte ESC sequences
        s = s.replacingOccurrences(of: #"\x1B[@-Z\\-_]"#, with: " ", options: .regularExpression)
        // Keep printable ASCII + whitespace, collapse excessive spaces
        s = s.replacingOccurrences(of: #"[^\x09\x0A\x20-\x7E]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        return s
    }

    /// Parses rendered text from Claude Code's `/usage` screen into normalized `LimitWindow`s.
    public static func parseCLIUsageOutput(_ rawText: String, now: Date = Date()) -> [LimitWindow] {
        let text = stripANSI(rawText)
        let markers: [(pattern: String, kind: String)] = [
            (#"Current session\b"#, "session"),
            (#"Current week\s*\(([^)]+)\)"#, "week")
        ]

        struct MatchSection {
            let range: Range<String.Index>
            let kind: String
            let qualifier: String
        }

        var sections: [MatchSection] = []
        for m in markers {
            guard let regex = try? NSRegularExpression(pattern: m.pattern, options: [.caseInsensitive]) else { continue }
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            for match in matches {
                guard let r = Range(match.range, in: text) else { continue }
                var qual = ""
                if match.numberOfRanges > 1, let qr = Range(match.range(at: 1), in: text) {
                    qual = String(text[qr]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                sections.append(MatchSection(range: r, kind: m.kind, qualifier: qual))
            }
        }
        sections.sort { $0.range.lowerBound < $1.range.lowerBound }

        var limits: [LimitWindow] = []
        var seenTitles: Set<String> = []

        for idx in 0..<sections.count {
            let sec = sections[idx]
            let sliceStart = sec.range.upperBound
            let sliceEnd = (idx + 1 < sections.count) ? sections[idx + 1].range.lowerBound : text.endIndex
            let snippet = String(text[sliceStart..<sliceEnd])

            // Strip any leading multiplier badge like "2x" or "20x" before matching percentage
            let cleanedSnippet = snippet.replacingOccurrences(of: #"\b\d+x(?=\s*\d)"#, with: " ", options: [.regularExpression, .caseInsensitive])
            guard let pctRegex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%\s*used"#, options: [.caseInsensitive]),
                  let pctMatch = pctRegex.firstMatch(in: cleanedSnippet, range: NSRange(cleanedSnippet.startIndex..., in: cleanedSnippet)),
                  let pctRange = Range(pctMatch.range(at: 1), in: cleanedSnippet),
                  let pctVal = Double(cleanedSnippet[pctRange]) else {
                continue
            }

            let percent = max(0.0, min(1.0, pctVal / 100.0))
            let resetsAt = parseClaudeResetDate(from: snippet, now: now)

            if sec.kind == "session" {
                guard seenTitles.insert("Session").inserted else { continue }
                limits.append(LimitWindow(label: "Session (5-hour)", title: "Session", percent: percent, resetsAt: resetsAt))
            } else if sec.qualifier.lowercased().contains("all models") {
                guard seenTitles.insert("Weekly").inserted else { continue }
                limits.append(LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: percent, resetsAt: resetsAt))
            } else if !sec.qualifier.isEmpty && percent > 0 {
                let title = "\(sec.qualifier) Weekly"
                guard seenTitles.insert(title).inserted else { continue }
                limits.append(LimitWindow(label: title, title: title, percent: percent, resetsAt: resetsAt))
            }
        }

        return limits
    }

    private static func parseClaudeResetDate(from snippet: String, now: Date) -> String {
        // Match e.g. "Resets 11:40pm (America/Sao_Paulo)" or "Resets Dec 28 at 8pm (America/Sao_Paulo)"
        if let regex = try? NSRegularExpression(pattern: #"Resets\s+([^(]+?)(?:\s*\(([^)]+)\))?(?:\s+\d+[hdms]|\s+day\b|\s+Up to|\s+What's|$)"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: snippet, range: NSRange(snippet.startIndex..., in: snippet)),
           let timeRange = Range(match.range(at: 1), in: snippet) {
            let rawTime = String(snippet[timeRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            var tz = TimeZone.current
            if match.numberOfRanges > 2, let tzRange = Range(match.range(at: 2), in: snippet) {
                let tzId = String(snippet[tzRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let resolved = TimeZone(identifier: tzId) { tz = resolved }
            }
            if let parsed = parseHumanResetTime(rawTime, timeZone: tz, now: now) {
                return PulseFormatting.iso8601Now(parsed)
            }
        }

        // Fallback: "1h 12m of 5h" -> remaining = 5h - elapsed
        if let regex = try? NSRegularExpression(pattern: #"(?:(\d+)h\s*)?(?:(\d+)m)?\s*of\s*5h"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: snippet, range: NSRange(snippet.startIndex..., in: snippet)) {
            let h = (match.range(at: 1).location != NSNotFound ? Range(match.range(at: 1), in: snippet).flatMap { Int(snippet[$0]) } : nil) ?? 0
            let m = (match.range(at: 2).location != NSNotFound ? Range(match.range(at: 2), in: snippet).flatMap { Int(snippet[$0]) } : nil) ?? 0
            let remainingSec = max(60, 5 * 3600 - (h * 3600 + m * 60))
            return PulseFormatting.iso8601Now(now.addingTimeInterval(TimeInterval(remainingSec)))
        }
        return ""
    }

    private static func parseHumanResetTime(_ raw: String, timeZone: TimeZone, now: Date) -> Date? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let nowComps = cal.dateComponents([.year, .month, .day], from: now)
        let year = nowComps.year ?? 2026

        // Format 1: "Dec 28 at 8pm" or "Dec 28 at 8:30pm" or "Dec 28, 8pm"
        let cleaned = raw
            .replacingOccurrences(of: " at ", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone

        for fmt in ["yyyy MMM d h:mma", "yyyy MMM d ha", "yyyy MMM d HH:mm"] {
            df.dateFormat = fmt
            if var d = df.date(from: "\(year) \(cleaned)") {
                // Handle year rollover (e.g. Dec 26 -> Jan 2)
                if d.timeIntervalSince(now) < -30 * 86400, let nextYear = cal.date(byAdding: .year, value: 1, to: d) {
                    d = nextYear
                }
                return d
            }
        }

        // Format 2: Time-only today/tomorrow e.g. "11:40pm" or "8pm"
        let todayPrefix = String(format: "%04d-%02d-%02d", year, nowComps.month ?? 1, nowComps.day ?? 1)
        for fmt in ["yyyy-MM-dd h:mma", "yyyy-MM-dd ha", "yyyy-MM-dd HH:mm"] {
            df.dateFormat = fmt
            if var d = df.date(from: "\(todayPrefix) \(cleaned)") {
                if d <= now, let tomorrow = cal.date(byAdding: .day, value: 1, to: d) {
                    d = tomorrow
                }
                return d
            }
        }
        return nil
    }

    /// Parses Anthropic `/api/oauth/usage` JSON payload into normalized LimitWindow list.
    public static func parseUsagePayload(_ payload: [String: Any]) -> [LimitWindow] {
        var limits: [LimitWindow] = []

        if let session = payload["five_hour"] as? [String: Any],
           let pct = normalizeUtilization(session["utilization"]) {
            limits.append(LimitWindow(
                label: "Session (5-hour)",
                title: "Session",
                percent: pct,
                resetsAt: normalizeResetAt(session["resets_at"])
            ))
        }

        if let weekly = payload["seven_day"] as? [String: Any],
           let pct = normalizeUtilization(weekly["utilization"]) {
            limits.append(LimitWindow(
                label: "Weekly (7-day)",
                title: "Weekly",
                percent: pct,
                resetsAt: normalizeResetAt(weekly["resets_at"])
            ))
        }

        // Legacy per-model weekly keys when present
        let legacyScoped: [(key: String, title: String)] = [
            ("seven_day_opus", "Opus Weekly"),
            ("seven_day_sonnet", "Sonnet Weekly")
        ]
        var seenScoped: Set<String> = []

        // Modern `limits` array for model-scoped allowances
        if let entries = payload["limits"] as? [[String: Any]] {
            for entry in entries {
                guard let scope = entry["scope"] as? [String: Any],
                      let model = scope["model"] as? [String: Any] else { continue }
                let name = ((model["display_name"] as? String) ?? (model["id"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let kind = ((entry["kind"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, let pct = normalizeUtilization(entry["percent"]) else { continue }
                let win = scopedWindowKind(kind)
                let title = win.isEmpty ? name : "\(name) \(win)"
                let dedupKey = "\(name)|\(kind)"
                guard !seenScoped.contains(dedupKey) else { continue }
                seenScoped.insert(dedupKey)
                limits.append(LimitWindow(
                    label: title,
                    title: title,
                    percent: pct,
                    resetsAt: normalizeResetAt(entry["resets_at"])
                ))
            }
        }

        for item in legacyScoped {
            if let bucket = payload[item.key] as? [String: Any],
               let pct = normalizeUtilization(bucket["utilization"]),
               pct > 0,
               !limits.contains(where: { $0.title.caseInsensitiveCompare(item.title) == .orderedSame }) {
                limits.append(LimitWindow(
                    label: item.title,
                    title: item.title,
                    percent: pct,
                    resetsAt: normalizeResetAt(bucket["resets_at"])
                ))
            }
        }

        return limits
    }

    private static func scopedWindowKind(_ kind: String) -> String {
        let lower = kind.lowercased()
        if lower.contains("month") { return "Monthly" }
        if lower.contains("week") || lower.contains("day") { return "Weekly" }
        if lower.contains("hour") || lower.contains("session") { return "Session" }
        return ""
    }

    private static func normalizeUtilization(_ value: Any?) -> Double? {
        guard let value, !PulseFormatting.isJSONBoolean(value) else { return nil }
        let raw: Double?
        if let d = value as? Double {
            raw = d
        } else if let i = value as? Int {
            raw = Double(i)
        } else if let s = value as? String {
            raw = Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: ""))
        } else {
            raw = nil
        }
        guard let n = raw, n.isFinite, n >= 0 else { return nil }
        return min(1.0, n / 100.0)
    }

    private static func normalizeResetAt(_ value: Any?) -> String {
        guard let value else { return "" }
        if let date = PulseFormatting.parseTimestamp(value) {
            return PulseFormatting.iso8601Now(date)
        }
        if let s = value as? String {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    // MARK: - Local Transcript & Fallback Scanner

    public func scanLocalStats(referenceDate: Date = Date()) -> LocalStatsAccumulator {
        let stats = LocalStatsAccumulator(referenceDate: referenceDate)
        let projectsDir = claudeDir.appendingPathComponent("projects", isDirectory: true)
        let jsonlFiles = findJSONLFiles(under: projectsDir)

        if !jsonlFiles.isEmpty {
            scanProjectTranscripts(jsonlFiles, into: stats)
            return stats
        }

        // Fallback to stats-cache.json + history.jsonl
        scanStatsCacheFallback(into: stats)
        return stats
    }

    private func findJSONLFiles(under dir: URL) -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "jsonl" {
                results.append(fileURL)
            }
        }
        return results
    }

    private struct ReplyEntry {
        let model: String
        let day: String?
        let session: String
        let input: Int
        let output: Int
        let cacheRead: Int
        let cacheWrite: Int
    }

    private func scanProjectTranscripts(_ files: [URL], into stats: LocalStatsAccumulator) {
        var dedupReplies: [String: ReplyEntry] = [:]
        var seenPrompts: Set<String> = []

        for fileURL in files {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            var lineNo = 0
            for rawLine in content.split(whereSeparator: \.isNewline) {
                lineNo += 1
                // Fast pre-filter before JSON parsing
                if !rawLine.contains("\"usage\":") && !rawLine.contains("\"user\"") {
                    continue
                }
                guard let lineData = rawLine.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                let type = parsed["type"] as? String
                let message = (parsed["message"] as? [String: Any]) ?? [:]
                let sessionId = (parsed["sessionId"] as? String) ?? fileURL.deletingPathExtension().lastPathComponent
                let day: String? = {
                    if let d = PulseFormatting.parseTimestamp(parsed["timestamp"] ?? message["timestamp"]) {
                        return PulseFormatting.localDateString(d)
                    }
                    return nil
                }()

                if type == "user" {
                    let isMeta = (parsed["isMeta"] as? Bool) == true
                    let isSidechain = (parsed["isSidechain"] as? Bool) == true
                    if !isMeta && !isSidechain && isTypedPrompt(parsed: parsed, message: message) {
                        let key = (parsed["uuid"] as? String) ?? "\(fileURL.path):\(lineNo)"
                        if seenPrompts.insert(key).inserted {
                            stats.addPrompts(day: day, session: sessionId, count: 1)
                        }
                    }
                    continue
                }

                let role = message["role"] as? String
                guard type == "assistant" || role == "assistant" else { continue }
                guard let usage = (message["usage"] as? [String: Any]) ?? (parsed["usage"] as? [String: Any]) else { continue }

                let inputTokens = intToken(usage["input_tokens"] ?? usage["inputTokens"])
                let outputTokens = intToken(usage["output_tokens"] ?? usage["outputTokens"])
                let cacheRead = intToken(usage["cache_read_input_tokens"] ?? usage["cacheReadInputTokens"])
                let cacheWrite = intToken(usage["cache_creation_input_tokens"] ?? usage["cacheCreationInputTokens"])
                guard inputTokens + outputTokens + cacheRead + cacheWrite > 0 else { continue }

                let model = (message["model"] as? String) ?? (parsed["model"] as? String) ?? "claude"
                if model == "<synthetic>" { continue }

                let messageId = (message["id"] as? String) ?? (parsed["messageId"] as? String) ?? ""
                let requestId = (parsed["requestId"] as? String) ?? ""
                let key: String
                if !messageId.isEmpty {
                    key = requestId.isEmpty ? messageId : "\(messageId):\(requestId)"
                } else {
                    let uuid = (parsed["uuid"] as? String) ?? requestId
                    key = "\(fileURL.path):\(uuid.isEmpty ? String(lineNo) : uuid)"
                }

                if let existing = dedupReplies[key], outputTokens < existing.output {
                    continue
                }
                dedupReplies[key] = ReplyEntry(
                    model: model,
                    day: day,
                    session: sessionId,
                    input: inputTokens,
                    output: outputTokens,
                    cacheRead: cacheRead,
                    cacheWrite: cacheWrite
                )
            }
        }

        for reply in dedupReplies.values {
            stats.addTokens(
                day: reply.day,
                session: reply.session,
                model: reply.model,
                input: reply.input,
                output: reply.output,
                cacheRead: reply.cacheRead,
                cacheWrite: reply.cacheWrite
            )
        }
    }

    private func isTypedPrompt(parsed: [String: Any], message: [String: Any]) -> Bool {
        let content = message["content"] ?? parsed["content"]
        if let str = content as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("<local-command") || trimmed.hasPrefix("<command-name>") {
                return false
            }
            return Self.isHistoryPrompt(trimmed)
        }
        if let arr = content as? [[String: Any]] {
            // Skip tool_result-only user turns
            for block in arr {
                if (block["type"] as? String) == "text",
                   let text = block["text"] as? String,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return Self.isHistoryPrompt(text)
                }
            }
            return false
        }
        return false
    }

    public static func isHistoryPrompt(_ display: String) -> Bool {
        let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !trimmed.hasPrefix("/") { return true }
        let name = trimmed.dropFirst().split(whereSeparator: \.isWhitespace).first.map { String($0).lowercased() } ?? ""
        return !localCommands.contains(name)
    }

    private func scanStatsCacheFallback(into stats: LocalStatsAccumulator) {
        let cacheFile = claudeDir.appendingPathComponent("stats-cache.json")
        if let data = try? Data(contentsOf: cacheFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let dailyTokens = obj["dailyModelTokens"] as? [[String: Any]] {
                for entry in dailyTokens {
                    guard let date = entry["date"] as? String,
                          let byModel = entry["tokensByModel"] as? [String: Any] else { continue }
                    for (model, countVal) in byModel {
                        let c = intToken(countVal)
                        if c > 0 {
                            stats.addTokens(day: date, session: nil, model: model, input: c, output: 0, cacheRead: 0, cacheWrite: 0)
                        }
                    }
                }
            }
        }

        // Also count today's prompts from history.jsonl
        let historyFile = claudeDir.appendingPathComponent("history.jsonl")
        guard let content = try? String(contentsOf: historyFile, encoding: .utf8) else { return }
        for line in content.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            guard let date = PulseFormatting.parseTimestamp(entry["timestamp"]) else { continue }
            let display = (entry["display"] as? String) ?? ""
            guard Self.isHistoryPrompt(display) else { continue }
            let day = PulseFormatting.localDateString(date)
            let sessionId = entry["sessionId"] as? String
            stats.addPrompts(day: day, session: sessionId, count: 1)
        }
    }

    private func intToken(_ val: Any?) -> Int {
        if let i = val as? Int { return max(0, i) }
        if let d = val as? Double, d.isFinite { return max(0, Int(d)) }
        if let s = val as? String, let i = Int(s) { return max(0, i) }
        return 0
    }

    private func numericDouble(_ val: Any?) -> Double {
        if let d = val as? Double, d.isFinite { return d }
        if let i = val as? Int { return Double(i) }
        if let s = val as? String, let d = Double(s), d.isFinite { return d }
        return 0
    }
}
