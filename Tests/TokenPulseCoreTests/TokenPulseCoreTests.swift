import Foundation
import Testing
@testable import TokenPulseCore

@Suite("TokenPulse Core")
struct TokenPulseCoreTests {

    @Test("Formats token counts with K / M / B suffixes correctly")
    func tokenCountFormatting() {
        #expect(PulseFormatting.formatTokenCount(0) == "0")
        #expect(PulseFormatting.formatTokenCount(950) == "950")
        #expect(PulseFormatting.formatTokenCount(1_500) == "1.5K")
        #expect(PulseFormatting.formatTokenCount(24_800_000) == "24.8M")
        #expect(PulseFormatting.formatTokenCount(10_200_000_000) == "10.2B")
    }

    @Test("Formats reset countdown durations correctly")
    func durationFormatting() {
        #expect(PulseFormatting.formatDuration(seconds: 0) == "now")
        #expect(PulseFormatting.formatDuration(seconds: 30) == "1m")
        #expect(PulseFormatting.formatDuration(seconds: 4 * 3600 + 9 * 60) == "4h 9m")
        #expect(PulseFormatting.formatDuration(seconds: 3 * 86400 + 3 * 3600) == "3d 3h")
    }

    @Test("Formats friendly model names and plan labels correctly")
    func friendlyModelNamesAndPlans() {
        #expect(PulseFormatting.friendlyModelName("claude-opus-4-6-20260101") == "Opus 4.6")
        #expect(PulseFormatting.friendlyModelName("claude-sonnet-4-5") == "Sonnet 4.5")
        #expect(PulseFormatting.friendlyModelName("gpt-5.3-codex") == "GPT 5.3 Codex")
        #expect(PulseFormatting.friendlyModelName("gemini-3-pro") == "Gemini 3 Pro")

        #expect(PulseFormatting.claudePlanLabel(tier: "default_claude_max_20x", subscription: "max") == "Max 20x")
        #expect(PulseFormatting.claudePlanLabel(tier: "default_claude_max_5x", subscription: "team") == "Team 5x")
        #expect(PulseFormatting.claudePlanLabel(tier: "", subscription: "pro") == "Pro")
        #expect(PulseFormatting.codexPlanName("pro") == "Pro 200")
        #expect(PulseFormatting.codexPlanName("team") == "Business")
        #expect(PulseFormatting.codexPlanName("plus") == "Plus")
        #expect(PulseFormatting.agyTierLabel("Google AI Ultra") == "Ultra")
        #expect(PulseFormatting.agyTierLabel("Google AI Pro") == "Pro")
    }

    @Test("Attaches model-scoped windows as markers and zeros expired windows")
    func displayWindowsScopedAndExpired() {
        let now = Date()
        let future = PulseFormatting.iso8601Now(now.addingTimeInterval(7200))
        let past = PulseFormatting.iso8601Now(now.addingTimeInterval(-60))

        let record = UsageRecord(
            id: "claude",
            name: "Claude",
            limits: [
                LimitWindow(label: "Session (5-hour)", title: "Session", percent: 0.72, resetsAt: past),
                LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: 0.45, resetsAt: future),
                LimitWindow(label: "Opus Weekly", title: "Opus Weekly", percent: 0.22, resetsAt: future)
            ]
        )

        let windows = record.displayWindows(at: now)
        #expect(windows.count == 2)
        #expect(windows[0].title == "Session")
        #expect(abs(windows[0].percent - 0.0) < 0.0001)
        #expect(windows[1].title == "Weekly")
        #expect(abs(windows[1].percent - 0.45) < 0.0001)
        #expect(windows[1].scoped.count == 1)
        #expect(windows[1].scoped[0].title == "Opus")
        #expect(abs(windows[1].scoped[0].percent - 0.22) < 0.0001)
    }

    @Test("Parses Claude OAuth usage payload including model-scoped limits")
    func claudeUsagePayloadParsing() {
        let payload: [String: Any] = [
            "five_hour": ["utilization": 54.0, "resets_at": "2026-12-27T07:00:00Z"],
            "seven_day": ["utilization": 31.0, "resets_at": "2026-12-31T00:00:00Z"],
            "limits": [
                [
                    "kind": "weekly_scoped",
                    "percent": 18.5,
                    "resets_at": "2026-12-31T00:00:00Z",
                    "scope": ["model": ["display_name": "Opus"]]
                ]
            ]
        ]
        let limits = ClaudeCodeCollector.parseUsagePayload(payload)
        #expect(limits.count == 3)
        #expect(limits[0].title == "Session")
        #expect(abs(limits[0].percent - 0.54) < 0.001)
        #expect(limits[1].title == "Weekly")
        #expect(abs(limits[1].percent - 0.31) < 0.001)
        #expect(limits[2].title == "Opus Weekly")
        #expect(abs(limits[2].percent - 0.185) < 0.001)
    }

    @Test("Parses official Claude CLI /usage screen output with zero Keychain access")
    func claudeCLIUsageScreenParsing() {
        let screen = """
        Current session  2x  14% used  Resets 11:40pm (America/Sao_Paulo)  1h 12m of 5h
        Current week (all models)  2x  3% used  Resets Dec 28 at 8pm (America/Sao_Paulo)  day 5 of 7
        Current week (Opus)  12% used  Resets Dec 28 at 8pm (America/Sao_Paulo)
        Current week (Fable)  0% used  Resets Dec 28 at 8pm (America/Sao_Paulo)
        """
        let refDate = PulseFormatting.parseISO8601("2026-12-26T22:50:00Z")!
        let limits = ClaudeCodeCollector.parseCLIUsageOutput(screen, now: refDate)
        #expect(limits.count == 3) // Fable 0% omitted, Opus 12% included
        #expect(limits[0].title == "Session")
        #expect(abs(limits[0].percent - 0.14) < 0.001)
        #expect(!limits[0].resetsAt.isEmpty)
        #expect(limits[1].title == "Weekly")
        #expect(abs(limits[1].percent - 0.03) < 0.001)
        #expect(!limits[1].resetsAt.isEmpty)
        #expect(limits[2].title == "Opus Weekly")
        #expect(abs(limits[2].percent - 0.12) < 0.001)
    }

    @Test("Deduplicates streamed Claude JSONL replies and excludes local slash commands")
    func claudeLocalTranscriptDeduplication() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tokenpulse-claude-test-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let nowISO = PulseFormatting.iso8601Now()
        let lines = [
            #"{"type":"user","uuid":"u1","sessionId":"s1","timestamp":"\#(nowISO)","message":{"role":"user","content":"Fix the bug"}}"#,
            #"{"type":"user","uuid":"u2","sessionId":"s1","timestamp":"\#(nowISO)","message":{"role":"user","content":"/usage"}}"#,
            #"{"type":"assistant","requestId":"r1","sessionId":"s1","timestamp":"\#(nowISO)","message":{"id":"m1","role":"assistant","model":"claude-opus-4-6","usage":{"input_tokens":100,"output_tokens":10,"cache_read_input_tokens":500,"cache_creation_input_tokens":50}}}"#,
            #"{"type":"assistant","requestId":"r1","sessionId":"s1","timestamp":"\#(nowISO)","message":{"id":"m1","role":"assistant","model":"claude-opus-4-6","usage":{"input_tokens":100,"output_tokens":250,"cache_read_input_tokens":500,"cache_creation_input_tokens":50}}}"#
        ].joined(separator: "\n") + "\n"
        try lines.write(to: proj.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let collector = ClaudeCodeCollector(claudeDir: tmp, homeDir: tmp, cacheDirectory: tmp, allowKeychain: false)
        let stats = collector.scanLocalStats()
        #expect(stats.todayPrompts == 1)
        #expect(stats.todaySessions.count == 1)
        #expect(stats.modelUsage["claude-opus-4-6"]?.outputTokens == 250)
        #expect(stats.todayTotalTokens == 900)
    }

    @Test("Parses Antigravity /usage groups, proto3 zero remainder, and ModelUsageStats protobuf")
    func antigravityLimitsAndProtobuf() {
        let data: [String: Any] = [
            "groups": [
                [
                    "displayName": "Gemini",
                    "buckets": [
                        ["window": "5h", "remainingFraction": 0.81, "resetTime": "2026-12-27T05:00:00Z"],
                        ["window": "weekly", "resetTime": "2026-12-31T00:00:00Z"]
                    ]
                ],
                [
                    "displayName": "Claude / GPT",
                    "buckets": [
                        ["window": "5h", "remainingFraction": 0.75, "resetTime": "2026-12-27T05:00:00Z"]
                    ]
                ]
            ]
        ]

        let limits = AntigravityCollector.extractLimits(from: data)
        #expect(limits?.count == 3)
        #expect(limits?[0].title == "Session")
        #expect(abs((limits?[0].percent ?? -1) - 0.19) < 0.001)
        #expect(limits?[1].title == "Weekly")
        #expect(abs((limits?[1].percent ?? -1) - 1.0) < 0.001)
        #expect(limits?[2].title == "Claude/GPT Session")
        #expect(abs((limits?[2].percent ?? -1) - 0.25) < 0.001)

        let protoBytes = Data([0x10, 0x78, 0x18, 0x2D, 0x28, 0xAC, 0x02])
        let decoded = AntigravityCollector.decodeModelUsageProtobuf(protoBytes)
        #expect(decoded?.input == 120)
        #expect(decoded?.output == 45)
        #expect(decoded?.cacheRead == 300)
    }

    @Test("Parses Codex app-server RPC and wham/usage HTTP fallback payloads")
    func codexAppServerAndWhamParsing() {
        let rpcResult: [String: Any] = [
            "rateLimitsByLimitId": [
                "codex": [
                    "planType": "pro",
                    "primary": ["usedPercent": 42.0, "windowDurationMins": 300, "resetsAt": 1800000000],
                    "secondary": ["usedPercent": 15.0, "windowDurationMins": 10080, "resetsAt": 1800500000]
                ]
            ],
            "rateLimitResetCredits": [
                "credits": [
                    ["status": "available", "expiresAt": 1801000000]
                ]
            ]
        ]

        let parsed = CodexCollector.parseAppServerResult(rpcResult)
        #expect(parsed.tierLabel == "Pro 200")
        #expect(parsed.limits.count == 2)
        #expect(parsed.limits[0].title == "Session")
        #expect(abs(parsed.limits[0].percent - 0.42) < 0.001)
        #expect(parsed.limits[1].title == "Weekly")
        #expect(abs(parsed.limits[1].percent - 0.15) < 0.001)
        #expect(parsed.resetCredits?.available == 1)

        let wham: [String: Any] = [
            "plan_type": "plus",
            "primary_window": ["used_percent": 25.0, "reset_after_seconds": 7200],
            "secondary_window": ["used_percent": 60.0, "reset_after_seconds": 200000]
        ]
        let whamParsed = CodexCollector.parseWhamUsagePayload(wham)
        #expect(whamParsed.tierLabel == "Plus")
        #expect(whamParsed.limits.count == 2)
        #expect(abs(whamParsed.limits[0].percent - 0.25) < 0.001)
        #expect(abs(whamParsed.limits[1].percent - 0.60) < 0.001)
    }

    @Test("Loads all 11 official Themes and persists LimitsCache accurately")
    func themesAndCachePersistence() {
        #expect(PulseTheme.allThemes.count == 11)
        #expect(PulseTheme.theme(id: "tokyo-night").isLight == false)
        #expect(PulseTheme.theme(id: "catppuccin-latte").isLight == true)
        #expect(PulseTheme.theme(id: "flexoki-light").isLight == true)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tokenpulse-cache-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cache = LimitsCache(providerId: "claude", cacheDirectory: tmp)
        let future = PulseFormatting.iso8601Now(Date().addingTimeInterval(3600))
        cache.save(limits: [LimitWindow(label: "Session", percent: 0.35, resetsAt: future)], tierLabel: "Max 20x")
        #expect(cache.isFresh(force: false) == true)
        #expect(cache.isFresh(force: true) == false)
        let kept = cache.keptLimits()
        #expect(kept.limits.count == 1)
        #expect(kept.payload?.tierLabel == "Max 20x")
    }

    @Test("Maintains valid SemVer version string")
    func validSemVerVersion() {
        let pattern = #"^\d+\.\d+\.\d+$"#
        #expect(TokenPulseVersion.current.range(of: pattern, options: .regularExpression) != nil)
        #expect(Int(TokenPulseVersion.buildNumber) != nil)
    }

    @Test("Formats HotKeyBinding symbols and preserves backward-compatible AppSettings decoding")
    func hotKeyFormattingAndSettingsMigration() throws {
        #expect(HotKeyBinding.defaultTogglePanel.displayString == "⌃⌥X")
        #expect(HotKeyBinding.defaultLaunchAgent.displayString == "⌃⌥A")
        let custom = HotKeyBinding(
            keyCode: 36,
            modifiers: HotKeyBinding.cmdMask | HotKeyBinding.shiftMask,
            enabled: true
        )
        #expect(custom.displayString == "⇧⌘↩")

        // Simulate legacy v1.0.x settings JSON without hotkey or language keys
        let legacyJSON = #"{"themeId":"ristretto","defaultProviderId":"codex","refreshIntervalSeconds":300}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.themeId == "ristretto")
        #expect(decoded.defaultProviderId == "codex")
        #expect(decoded.togglePanelHotKey == .defaultTogglePanel)
        #expect(decoded.launchDefaultAgentHotKey == .defaultLaunchAgent)
        #expect(decoded.language == .system)
    }

    @Test("Resolves macOS system language automatically and respects manual L10n overrides")
    func localizationSystemAndOverrides() {
        let sysPT = L10n(preference: .system, preferredLanguages: ["pt-BR", "en-US"])
        #expect(sysPT.isPortuguese == true)
        #expect(sysPT.heroAgents == "Agentes")
        #expect(sysPT.windowTitle("Session") == "Sessão")
        #expect(sysPT.windowTitle("Weekly") == "Semanal")
        #expect(sysPT.windowTitle("Opus Weekly") == "Opus Semanal")
        #expect(PulseFormatting.formatDuration(seconds: 0, l10n: sysPT) == "agora")

        let sysEN = L10n(preference: .system, preferredLanguages: ["en-US"])
        #expect(sysEN.isPortuguese == false)
        #expect(sysEN.heroAgents == "Agents")
        #expect(sysEN.windowTitle("Session") == "Session")
        #expect(PulseFormatting.formatDuration(seconds: 0, l10n: sysEN) == "now")

        let forcedPT = L10n(preference: .ptBR, preferredLanguages: ["en-US"])
        #expect(forcedPT.isPortuguese == true)
        #expect(forcedPT.tileSettings == "Ajustes")

        let forcedEN = L10n(preference: .en, preferredLanguages: ["pt-BR"])
        #expect(forcedEN.isPortuguese == false)
        #expect(forcedEN.tileSettings == "Settings")
    }

    @Test("Detects signed-out state accurately across Claude, Antigravity, and Codex collectors")
    func signedOutDetectionAcrossProviders() throws {
        // 1. Claude CLI auth status JSON parsing (logged out & logged in)
        let claudeOut = ClaudeCodeCollector.parseCLIAuthStatus(#"{"loggedIn":false,"authMethod":"none"}"#)
        #expect(claudeOut.known == true)
        #expect(claudeOut.loggedIn == false)

        let claudeIn = ClaudeCodeCollector.parseCLIAuthStatus(#"{"loggedIn":true,"email":"dev@example.com","planTier":"max_5x"}"#)
        #expect(claudeIn.known == true)
        #expect(claudeIn.loggedIn == true)
        #expect(claudeIn.email == "dev@example.com")
        #expect(claudeIn.tier == "max_5x")

        // 2. Antigravity plain-text & JSON auth error classification
        #expect(AntigravityCollector.isAuthErrorOutput("Authentication required. Please run agy login.") == true)
        #expect(AntigravityCollector.isAuthErrorOutput("Error: Not logged in") == true)
        #expect(AntigravityCollector.isAuthErrorOutput("HTTP 401 Unauthorized") == true)
        #expect(AntigravityCollector.isAuthErrorOutput("connection timed out") == false)

        // 3. Codex collector on a brand-new empty CODEX_HOME (clears stale limits cache and marks signed-out)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tokenpulse-signedout-\(UUID().uuidString)")
        let emptyCodexHome = tmp.appendingPathComponent("codex-missing", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let staleCache = LimitsCache(providerId: "codex", cacheDirectory: cacheDir)
        staleCache.save(
            limits: [LimitWindow(label: "Session", percent: 0.40, resetsAt: PulseFormatting.iso8601Now(Date().addingTimeInterval(3600)))],
            tierLabel: "Plus",
            accountName: "old@example.com"
        )
        #expect(staleCache.load() != nil)

        // Create empty directory so test works even in environments without `codex` on PATH
        try FileManager.default.createDirectory(at: emptyCodexHome, withIntermediateDirectories: true)
        let codex = CodexCollector(codexHome: emptyCodexHome, cacheDirectory: cacheDir)
        let codexRec = codex.collect(force: true, probeLive: true)
        #expect(codexRec.isSignedOut == true)
        #expect(codexRec.usageStatusText == "Waiting for auth")
        #expect(codexRec.limits.isEmpty)
        #expect(codexRec.tierLabel.isEmpty)
        #expect(codexRec.ready == true)
        #expect(staleCache.load() == nil)
    }

    @Test("Preserves JSON numeric 0 and 1 quota values while rejecting actual booleans across all collectors")
    func jsonZeroAndOneNotConfusedWithBooleans() throws {
        // 1. Direct helper checks using JSONSerialization (NSNumber 0/1 vs CFBoolean true/false)
        let sampleData = #"{"zero":0,"one":1,"num":42,"t":true,"f":false,"str":"0"}"#.data(using: .utf8)!
        let sample = try #require(try JSONSerialization.jsonObject(with: sampleData) as? [String: Any])
        #expect(PulseFormatting.isJSONBoolean(sample["zero"]!) == false)
        #expect(PulseFormatting.isJSONBoolean(sample["one"]!) == false)
        #expect(PulseFormatting.isJSONBoolean(sample["num"]!) == false)
        #expect(PulseFormatting.isJSONBoolean(sample["t"]!) == true)
        #expect(PulseFormatting.isJSONBoolean(sample["f"]!) == true)
        #expect(PulseFormatting.isJSONBoolean(sample["str"]!) == false)
        #expect(PulseFormatting.isJSONBoolean(true) == true)
        #expect(PulseFormatting.isJSONBoolean(false) == true)
        #expect(PulseFormatting.isJSONBoolean(0) == false)
        #expect(PulseFormatting.isJSONBoolean(1) == false)

        // 2. Codex app-server RPC payload with usedPercent: 0 and 1 (real JSONSerialization NSNumbers)
        let codexRPCJSON = #"""
        {
          "rateLimitsByLimitId": {
            "codex": {
              "planType": "team",
              "primary": {"usedPercent": 0, "windowDurationMins": 300, "resetsAt": 1798428479},
              "secondary": {"usedPercent": 1, "windowDurationMins": 10080, "resetsAt": 1799015279}
            }
          }
        }
        """#.data(using: .utf8)!
        let codexRPC = try #require(try JSONSerialization.jsonObject(with: codexRPCJSON) as? [String: Any])
        let parsedRPC = CodexCollector.parseAppServerResult(codexRPC)
        #expect(parsedRPC.tierLabel == "Business")
        #expect(parsedRPC.limits.count == 2)
        #expect(parsedRPC.limits[0].title == "Session")
        #expect(abs(parsedRPC.limits[0].percent - 0.0) < 0.0001)
        #expect(parsedRPC.limits[1].title == "Weekly")
        #expect(abs(parsedRPC.limits[1].percent - 0.01) < 0.0001)

        // 3. Codex wham/usage payload with used_percent: 0 and 1, plus boolean rejection
        let whamJSON = #"""
        {
          "plan_type": "team",
          "rate_limit": {
            "primary_window": {"used_percent": 0, "reset_after_seconds": 17343, "reset_at": 1798428479},
            "secondary_window": {"used_percent": 1, "reset_after_seconds": 604143, "reset_at": 1799015279}
          }
        }
        """#.data(using: .utf8)!
        let whamObj = try #require(try JSONSerialization.jsonObject(with: whamJSON) as? [String: Any])
        let parsedWham = CodexCollector.parseWhamUsagePayload(whamObj)
        #expect(parsedWham.limits.count == 2)
        #expect(abs(parsedWham.limits[0].percent - 0.0) < 0.0001)
        #expect(abs(parsedWham.limits[1].percent - 0.01) < 0.0001)

        let badWhamJSON = #"{"rate_limit":{"primary_window":{"used_percent":false},"secondary_window":{"used_percent":true}}}"#.data(using: .utf8)!
        let badWhamObj = try #require(try JSONSerialization.jsonObject(with: badWhamJSON) as? [String: Any])
        #expect(CodexCollector.parseWhamUsagePayload(badWhamObj).limits.isEmpty)

        // 4. Claude OAuth usage payload with utilization: 0 and 1, plus boolean rejection
        let claudeJSON = #"""
        {
          "five_hour": {"utilization": 0, "resets_at": "2026-12-28T02:20:00Z"},
          "seven_day": {"utilization": 1, "resets_at": "2026-12-28T23:00:00Z"}
        }
        """#.data(using: .utf8)!
        let claudeObj = try #require(try JSONSerialization.jsonObject(with: claudeJSON) as? [String: Any])
        let parsedClaude = ClaudeCodeCollector.parseUsagePayload(claudeObj)
        #expect(parsedClaude.count == 2)
        #expect(abs(parsedClaude[0].percent - 0.0) < 0.0001)
        #expect(abs(parsedClaude[1].percent - 0.01) < 0.0001)

        // 5. Antigravity /usage payload with remainingFraction: 1 (0% used) and 0 (100% used)
        let agyJSON = #"""
        {
          "groups": [
            {
              "displayName": "Gemini",
              "buckets": [
                {"window": "5h", "remainingFraction": 1, "resetTime": "2026-12-28T01:18:22Z"},
                {"window": "weekly", "remainingFraction": 0, "resetTime": "2027-01-02T21:15:02Z"}
              ]
            }
          ]
        }
        """#.data(using: .utf8)!
        let agyObj = try #require(try JSONSerialization.jsonObject(with: agyJSON) as? [String: Any])
        let parsedAgy = try #require(AntigravityCollector.extractLimits(from: agyObj))
        #expect(parsedAgy.count == 2)
        #expect(abs(parsedAgy[0].percent - 0.0) < 0.0001)
        #expect(abs(parsedAgy[1].percent - 1.0) < 0.0001)
    }

    @Test("Compares release versions numerically and ignores malformed tags")
    func updateVersionComparison() {
        #expect(UpdateChecker.isNewer("0.9.1", than: "0.9.0"))
        #expect(UpdateChecker.isNewer("v0.10.0", than: "0.9.9"))
        #expect(UpdateChecker.isNewer("1.0.0", than: "0.99.99"))
        #expect(!UpdateChecker.isNewer("0.9.1", than: "0.9.1"))
        #expect(!UpdateChecker.isNewer("0.9.0", than: "0.9.1"))
        for bad in ["", "v", "1.0", "1.0.0-beta", "1..0", "1.0.0.1", "-1.0.0", "latest"] {
            #expect(!UpdateChecker.isNewer(bad, than: "0.0.1"), "accepted \(bad)")
        }
    }

    @Test("Reads the version from a GitHub release and rejects other payloads")
    func updateReleaseParsing() {
        #expect(UpdateChecker.latestVersion(from: Data(#"{"tag_name":"v0.9.1","draft":false}"#.utf8)) == "0.9.1")
        #expect(UpdateChecker.latestVersion(from: Data(#"{"message":"Not Found"}"#.utf8)) == nil)
        #expect(UpdateChecker.latestVersion(from: Data("<html>".utf8)) == nil)
    }

    @Test("Checks for updates at most once a day")
    func updateCheckSchedule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UpdateChecker.isDue(lastCheckedAt: 0, now: now))
        #expect(!UpdateChecker.isDue(lastCheckedAt: 1_800_000_000 - 3600, now: now))
        #expect(UpdateChecker.isDue(lastCheckedAt: 1_800_000_000 - 86_400, now: now))
        #expect(UpdateChecker.isDue(lastCheckedAt: 1_800_000_000 + 3600, now: now))
    }

    @Test("Settings saved by 0.9.0 keep their values and enable update checks")
    func settingsFromOlderVersion() throws {
        let old = Data(#"{"themeId":"gruvbox","alarmThresholdPercent":80}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(decoded.themeId == "gruvbox")
        #expect(decoded.alarmThresholdPercent == 80)
        #expect(decoded.checkForUpdates)
        #expect(decoded.latestKnownVersion.isEmpty)
    }
}
