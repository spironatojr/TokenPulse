import Foundation
import Testing
@testable import TokenPulseCore

@Suite("Adding providers, Grok and Kimi")
struct ProvidersTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tokenpulse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ object: Any, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    private func reply(_ status: Int, _ object: Any = [String: Any](), transportError: Bool = false) -> HTTPJSONResponse {
        HTTPJSONResponse(
            statusCode: status, headers: [:],
            data: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(),
            transportError: transportError, errorDescription: nil
        )
    }

    private func iso(_ offset: TimeInterval) -> String { PulseFormatting.iso8601Now(Date().addingTimeInterval(offset)) }

    // MARK: - Which providers are listed

    private let used = UsageRecord(id: "grok", name: "Grok", ready: true, totalSessions: 2)
    private let unused = UsageRecord(id: "kimi", name: "Kimi", ready: false)

    @Test("Lists providers in use or added, and never removed ones")
    func visibility() {
        var settings = AppSettings()
        #expect(settings.visibleRecords(from: [used, unused]).map(\.id) == ["grok"])
        settings.addProvider("kimi")
        #expect(settings.visibleRecords(from: [used, unused]).map(\.id) == ["grok", "kimi"])
        settings.removeProvider("grok")
        #expect(settings.visibleRecords(from: [used, unused]).map(\.id) == ["kimi"])
        settings.addProvider("grok")
        #expect(settings.visibleRecords(from: [used, unused]).map(\.id) == ["grok", "kimi"])
    }

    @Test("A signed-out provider with no history is not in use")
    func signedOutIsNotInUse() {
        #expect(!UsageRecord(id: "codex", name: "Codex", ready: true, usageStatusText: "Waiting for auth").isInUse)
        #expect(UsageRecord(id: "codex", name: "Codex", ready: true, accountName: "user@example.com").isInUse)
    }

    @Test("Upgrading keeps the three original providers listed")
    func upgradeKeepsProviders() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write(["themeId": "gruvbox"], to: dir.appendingPathComponent("macos-settings.json"))
        let settings = StateStore(baseDirectory: dir).loadSettings()
        #expect(settings.themeId == "gruvbox")
        #expect(settings.addedProviders == ["claude", "agy", "codex"])
    }

    @Test("Upgrading without a settings file keeps the original providers too")
    func upgradeWithoutSettingsFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StateStore(baseDirectory: dir)
        store.writeRecord(UsageRecord(id: "claude", name: "Claude"))
        #expect(store.loadSettings().addedProviders == ["claude", "agy", "codex"])
    }

    @Test("A new install starts empty and stays that way after records are written")
    func newInstallStartsEmpty() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StateStore(baseDirectory: dir)
        #expect(store.loadSettings().addedProviders.isEmpty)
        store.writeRecord(UsageRecord(id: "claude", name: "Claude"))
        #expect(store.loadSettings().addedProviders.isEmpty)
    }

    @Test("The default agent falls back to a listed provider")
    func defaultProviderFallback() {
        let settings = AppSettings()
        #expect(settings.effectiveDefaultProviderId(among: [used]) == "grok")
        #expect(settings.effectiveDefaultProviderId(among: []) == "claude")
    }

    @Test("Version 0.10.0 is newer than 0.9.1")
    func doubleDigitMinorVersion() {
        #expect(UpdateChecker.isNewer("0.10.0", than: "0.9.1"))
    }

    @Test("Finds a CLI in the folders its installer uses, even outside the app's PATH")
    func findsInstalledCLI() throws {
        let home = try tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(!ProcessRunner.isInstalled("tokenpulse-fake", home: home.path))
        for folder in [".grok/bin", ".npm-global/bin", ".nvm/versions/node/v24.0.0/bin"] {
            let file = home.appendingPathComponent(folder).appendingPathComponent("fake-\(folder.count)")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            #expect(ProcessRunner.isInstalled(file.lastPathComponent, home: home.path), "missed \(folder)")
        }
    }

    // MARK: - Grok

    private func grokHome(expiresIn: TimeInterval = 3600) throws -> URL {
        let home = try tempDir()
        try write(["https://auth.x.ai": [
            "key": "secret", "email": "user@example.com", "user_id": "u-1",
            "refresh_token": "r", "expires_at": iso(expiresIn)
        ]], to: home.appendingPathComponent("auth.json"))
        return home
    }

    @Test("Reads Grok weekly credits and the monthly quota")
    func grokLimits() throws {
        let home = try grokHome(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let credits = reply(200, ["config": [
            "currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "end": iso(86400)],
            "creditUsagePercent": 42.5, "isUnifiedBillingUser": true
        ]])
        let monthly = reply(200, ["config": ["monthlyLimit": ["val": 200], "used": ["val": 50], "billingPeriodEnd": iso(864000)]])
        let record = GrokCollector(grokHome: home, cacheDirectory: cache) { url, headers in
            #expect(headers["Authorization"] == "Bearer secret")
            return url.query == nil ? monthly : credits
        }.collect()
        #expect(record.limits.map(\.title) == ["Weekly", "Monthly"])
        #expect(record.limits.map(\.percent) == [0.425, 0.25])
        #expect(record.accountName == "user@example.com")
        #expect(record.isInUse && !record.limitsStale)
    }

    @Test("A Grok period with nothing used yet reads as zero")
    func grokZeroUsage() throws {
        let limits = GrokCollector.parseCredits(["config": ["currentPeriod": ["type": "WEEKLY", "end": iso(60)]]])
        #expect(limits?.percent == 0)
    }

    @Test("A lapsed Grok token pauses limits without asking to sign in again or calling xAI")
    func grokLapsedToken() throws {
        let home = try grokHome(expiresIn: -60), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let record = GrokCollector(grokHome: home, cacheDirectory: cache) { _, _ in
            Issue.record("must not call the network")
            return self.reply(500)
        }.collect()
        #expect(record.usageStatusText == "Limits paused")
        #expect(!record.isSignedOut)
    }

    @Test("A refused Grok token asks to sign in")
    func grokRefused() throws {
        let home = try grokHome(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let record = GrokCollector(grokHome: home, cacheDirectory: cache) { _, _ in self.reply(401) }.collect()
        #expect(record.isSignedOut)
    }

    @Test("Counts Grok turns once, splits cached input and skips subagent prompts")
    func grokLocalStats() throws {
        let home = try tempDir(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let turn: [String: Any] = ["endedAt": iso(0), "modelUsage": ["grok-4.7-build": [
            "inputTokens": 100, "cachedReadTokens": 60, "outputTokens": 10, "cacheCreationTokens": 5
        ]]]
        let other: [String: Any] = ["endedAt": iso(-1), "modelUsage": ["grok-4.7-build": ["inputTokens": 7]]]
        for (name, kind, turns) in [("a", "headless", [turn]), ("fork", "headless", [turn]), ("child", "subagent", [other])] {
            let dir = home.appendingPathComponent("sessions/ws/\(name)")
            try write(["last_active_at": iso(0), "session_kind": kind], to: dir.appendingPathComponent("summary.json"))
            try write(["turns": turns], to: dir.appendingPathComponent("usage.json"))
        }
        let record = GrokCollector(grokHome: home, cacheDirectory: cache) { _, _ in self.reply(500) }.collect()
        #expect(record.modelUsage["grok-4.7-build"] == TokenBucket(inputTokens: 47, outputTokens: 10, cacheReadInputTokens: 60, cacheCreationInputTokens: 5))
        #expect(record.totalPrompts == 1)
        #expect(record.totalSessions == 3)
    }

    // MARK: - Kimi

    private func kimiHome(file: String = "kimi-code.json", expiresIn: TimeInterval = 3600) throws -> URL {
        let home = try tempDir()
        try write([
            "access_token": "secret", "refresh_token": "r",
            "expires_at": Date().timeIntervalSince1970 + expiresIn
        ], to: home.appendingPathComponent("credentials/\(file)"))
        return home
    }

    @Test("Reads every Kimi quota window")
    func kimiLimits() throws {
        let home = try kimiHome(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let record = KimiCollector(kimiHome: home, cacheDirectory: cache) { url, _ in
            #expect(url.absoluteString == "https://api.kimi.com/coding/v1/usages")
            return self.reply(200, ["usages": [
                "limit_5h": ["used_ratio": 0.3, "reset_at": self.iso(3600)],
                "limit_7d": ["used_ratio": 0.6],
                "limit_month_total": ["used_ratio": 0.1],
                "limit_month_code": ["used_ratio": 0.2]
            ]])
        }.collect()
        #expect(record.limits.map(\.title) == ["Session", "Weekly", "Monthly", "Code Monthly"])
        #expect(record.limits.map(\.percent) == [0.3, 0.6, 0.1, 0.2])
        #expect(record.limits[0].resetDate != nil)
    }

    @Test("Reads the older Kimi quota shape")
    func kimiOlderShape() {
        let limits = KimiCollector.parseUsages([
            "usage": ["limit": "100", "remaining": "75"],
            "limits": [["window": ["duration": 300, "timeUnit": "TIME_UNIT_MINUTE"], "detail": ["limit": "10", "used": "5"]]]
        ])
        #expect(limits?.map(\.title) == ["Weekly", "Session"])
        #expect(limits?.map(\.percent) == [0.25, 0.5])
        #expect(KimiCollector.parseUsages(["error": "x"]) == nil)
    }

    @Test("A global Kimi sign-in uses the kimi.ai service")
    func kimiGlobalRegion() throws {
        let home = try kimiHome(file: KimiCollector.globalCredentialFile), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let record = KimiCollector(kimiHome: home, cacheDirectory: cache) { url, _ in
            #expect(url.host == "api.kimi.ai")
            return self.reply(200, ["usages": ["limit_7d": ["used_ratio": 0.5]]])
        }.collect()
        #expect(record.limits.count == 1)
    }

    @Test("A lapsed Kimi token keeps the last limits and leaves the credential untouched")
    func kimiLapsedToken() throws {
        let home = try kimiHome(expiresIn: -60), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        LimitsCache(providerId: "kimi", cacheDirectory: cache).save(limits: [LimitWindow(label: "Weekly", percent: 0.4)])
        let file = home.appendingPathComponent("credentials/kimi-code.json")
        let before = try Data(contentsOf: file)
        let record = KimiCollector(kimiHome: home, cacheDirectory: cache) { _, _ in
            Issue.record("must not call the network")
            return self.reply(500)
        }.collect()
        #expect(record.limits.map(\.percent) == [0.4])
        #expect(record.limitsStale && !record.isSignedOut)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("Kimi installed but never signed in is not in use")
    func kimiInstalledOnly() throws {
        let home = try tempDir(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let record = KimiCollector(kimiHome: home, cacheDirectory: cache) { _, _ in self.reply(500) }.collect()
        #expect(!record.isInUse && record.isSignedOut)
    }

    @Test("Counts Kimi requests and typed prompts once, leaving out other providers' models")
    func kimiLocalStats() throws {
        let home = try tempDir(), cache = try tempDir()
        defer { [home, cache].forEach { try? FileManager.default.removeItem(at: $0) } }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        let lines = """
        {"type":"turn.prompt","time":\(now),"promptId":"p1","agentId":"main","origin":{"kind":"user"}}
        {"type":"turn.prompt","time":\(now),"promptId":"p2","agentId":"main","origin":{"kind":"system"}}
        {"type":"usage.record","time":\(now),"agentId":"main","model":"kimi-code/k3","usage":{"inputOther":10,"output":5,"inputCacheRead":100,"inputCacheCreation":2}}
        {"type":"usage.record","time":\(now),"agentId":"main","model":"openai/gpt-5","usage":{"inputOther":999,"output":999}}
        """
        for session in ["s1", "fork"] {
            let dir = home.appendingPathComponent("sessions/ws/\(session)/agents/main")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try lines.write(to: dir.appendingPathComponent("wire.jsonl"), atomically: true, encoding: .utf8)
        }
        let record = KimiCollector(kimiHome: home, cacheDirectory: cache) { _, _ in self.reply(500) }.collect()
        #expect(record.modelUsage == ["k3": TokenBucket(inputTokens: 10, outputTokens: 5, cacheReadInputTokens: 100, cacheCreationInputTokens: 2)])
        #expect(record.totalPrompts == 1)
        #expect(record.todayTotalTokens == 117)
    }
}
