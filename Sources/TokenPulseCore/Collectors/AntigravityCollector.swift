import Foundation
import SQLite3

/// Collects Google Antigravity (`agy`) usage:
/// - Live rate limits via the official CLI (`agy -p /usage --output-format json --log-file /dev/null`)
/// - Display-only plan tier & email from local token metadata (never transmitting Antigravity tokens)
/// - Local token & session stats from `~/.gemini/antigravity-cli/` (`history.jsonl`,
///   `conversation_summaries.db`, `brain/*/.system_generated/logs/transcript.jsonl`, and `conversations/*.db`).
public struct AntigravityCollector: Sendable {
    public let appRoot: URL
    public let cacheDirectory: URL?

    public init(appRoot: URL? = nil, cacheDirectory: URL? = nil) {
        if let appRoot {
            self.appRoot = appRoot
        } else if let envDir = ProcessInfo.processInfo.environment["AGY_DIR"], !envDir.isEmpty {
            self.appRoot = URL(fileURLWithPath: (envDir as NSString).expandingTildeInPath)
        } else {
            self.appRoot = PulsePaths.homeDirectory.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        }
        self.cacheDirectory = cacheDirectory
    }

    public func collect(force: Bool = false, limitsOnly: Bool = false, probeCLI: Bool = true) -> UsageRecord {
        var record = UsageRecord(
            id: ProviderID.agy.rawValue,
            name: ProviderID.agy.displayName,
            hasLocalStats: true,
            hasPromptStats: true
        )

        // 1. Local stats scan
        let stats = scanLocalStats()
        stats.apply(to: &record)

        // 2. Display-only sign-in metadata (tier & email)
        let metadata = readDisplayLoginMetadata()
        let cache = LimitsCache(providerId: "agy", cacheDirectory: cacheDirectory)
        let (fallback, fetchedAtMs, cachedPayload) = cache.keptLimits()

        record.tierLabel = !metadata.tier.isEmpty ? metadata.tier : (cachedPayload?.tierLabel ?? "")
        record.accountName = !metadata.email.isEmpty ? metadata.email : (cachedPayload?.accountName ?? "")

        if record.tierLabel.isEmpty {
            if metadata.authMethod == "enterprise" { record.tierLabel = "Enterprise" }
            else if metadata.authMethod == "cloud" || metadata.authMethod == "vertex" { record.tierLabel = "Cloud" }
        }

        let agyBin = ProcessRunner.findExecutable(named: "agy")
        let hasAnyPresence = metadata.found || record.hasLocalStats || agyBin != nil || !fallback.isEmpty
        if !hasAnyPresence {
            record.ready = false
            return record
        }

        if !probeCLI {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = !fallback.isEmpty && !cache.isYoungerThan(900)
            record.ready = record.hasLocalStats || !fallback.isEmpty || metadata.found
            return record
        }

        if metadata.found && cache.isFresh(force: force, allowEmpty: true) {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = false
            record.ready = true
            return record
        }

        guard let bin = agyBin else {
            record.limits = fallback
            record.limitsFetchedAt = fetchedAtMs
            record.limitsStale = !fallback.isEmpty
            record.authHelpText = "Install `agy` to read Antigravity's limits."
            if fallback.isEmpty {
                record.usageStatusText = "Antigravity limits unavailable"
            }
            record.ready = record.hasLocalStats || !fallback.isEmpty
            return record
        }

        let probe = probeViaCLI(agyBinary: bin)
        if let limits = probe.limits {
            if !probe.tierLabel.isEmpty {
                record.tierLabel = probe.tierLabel
            }
            if !probe.email.isEmpty {
                record.accountName = probe.email
            }
            let savedAt = cache.save(limits: limits, tierLabel: record.tierLabel, accountName: record.accountName)
            record.limits = limits
            record.limitsFetchedAt = savedAt
            record.limitsStale = false
            record.usageStatusText = ""
            record.authHelpText = ""
            record.ready = true
            return record
        }

        if probe.errorKind == .auth || (!metadata.found && probe.errorKind != .transport) {
            cache.clear()
            record.tierLabel = ""
            record.accountName = ""
            record.limits = []
            record.limitsStale = false
            record.usageStatusText = !metadata.found ? "Waiting for auth" : "Sign-in expired"
            record.authHelpText = ProviderID.agy.defaultAuthHelp
            record.ready = true
            return record
        }

        record.limits = fallback
        record.limitsFetchedAt = fetchedAtMs
        record.limitsStale = !fallback.isEmpty
        let isTransport = (probe.errorKind == .transport)
        record.retryAdvised = isTransport
        record.authHelpText = isTransport
            ? "Couldn't reach Google's quota service. Retrying shortly."
            : "Couldn't read usage from `agy`."
        if fallback.isEmpty {
            record.usageStatusText = "Antigravity limits unavailable"
        }
        record.ready = record.hasLocalStats || !fallback.isEmpty || metadata.found
        return record
    }

    // MARK: - Display Metadata (read-only)

    private struct LoginMetadata {
        let found: Bool
        let email: String
        let tier: String
        let authMethod: String
    }

    private func readDisplayLoginMetadata() -> LoginMetadata {
        let tokenFiles = [
            appRoot.appendingPathComponent("antigravity-oauth-token-unified"),
            appRoot.appendingPathComponent("antigravity-oauth-token")
        ]
        var dicts: [[String: Any]] = []
        for file in tokenFiles {
            if let data = try? Data(contentsOf: file),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               !obj.isEmpty {
                dicts.append(obj)
            }
        }
        guard let data = dicts.first else {
            return LoginMetadata(found: false, email: "", tier: "", authMethod: "consumer")
        }
        let idToken = data["id_token"] as? String
        let claims = PulseFormatting.decodeJWTClaims(idToken)
        let email = (data["id_token_email"] as? String) ?? (claims["email"] as? String) ?? ""
        let rawTier = ((data["user_tier"] as? String) ?? (data["tier_display_name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let tier = rawTier.isEmpty ? "" : PulseFormatting.agyTierLabel(rawTier)
        let authMethod = (data["auth_method"] as? String) ?? "consumer"
        return LoginMetadata(found: true, email: email, tier: tier, authMethod: authMethod)
    }

    // MARK: - Official CLI `/usage` Probe

    private enum ProbeErrorKind {
        case none, auth, transport, other
    }

    private struct CLIProbeResult {
        let limits: [LimitWindow]?
        let tierLabel: String
        let email: String
        let errorKind: ProbeErrorKind
    }

    public static func isAuthErrorOutput(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "authentication required",
            "not logged in",
            "not authenticated",
            "please run agy login",
            "run `agy login`",
            "run agy login",
            "login required",
            "sign in",
            "sign-in",
            "unauthenticated",
            "unauthorized",
            "eligib",
            "401",
            "403"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private func probeViaCLI(agyBinary: String) -> CLIProbeResult {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ProcessRunner.defaultSearchPaths().joined(separator: ":")
        let defaultRoot = PulsePaths.homeDirectory.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true).standardizedFileURL.path
        if appRoot.standardizedFileURL.path != defaultRoot {
            env["AGY_DIR"] = appRoot.path
        }

        let res = ProcessRunner.run(
            executable: agyBinary,
            arguments: ["-p", "/usage", "--output-format", "json", "--log-file", "/dev/null"],
            environment: env,
            timeout: 25
        )
        let combined = res.stdout + "\n" + res.stderr
        if res.exitCode != 0 && Self.isAuthErrorOutput(combined) {
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .auth)
        }
        if combined.lowercased().contains("authentication required") {
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .auth)
        }
        if res.timedOut {
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .transport)
        }
        let trimmed = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .other)
        }

        let status = ((payload["status"] as? String) ?? "").uppercased()
        if res.exitCode != 0 || (!status.isEmpty && status != "SUCCESS") {
            let errText = "\((payload["error"] as? String) ?? "") \((payload["response"] as? String) ?? "") \(res.stderr)"
            if Self.isAuthErrorOutput(errText) {
                return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .auth)
            }
            if ["timeout", "timed out", "connection", "dial", "lookup", "dns", "network", "unreachable", "eof"]
                .contains(where: { errText.lowercased().contains($0) }) {
                return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .transport)
            }
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .other)
        }

        guard let command = payload["command"] as? [String: Any],
              let commandData = command["data"] as? [String: Any] else {
            return CLIProbeResult(limits: nil, tierLabel: "", email: "", errorKind: .other)
        }

        let extracted = Self.extractLimits(from: commandData)
        let tierRaw = (commandData["tierDisplayName"] as? String)
            ?? (commandData["tierName"] as? String)
            ?? (commandData["planName"] as? String)
            ?? (commandData["userTier"] as? String)
            ?? ""
        let tierId = (commandData["tierId"] as? String) ?? ""
        let tier = (!tierRaw.isEmpty || !tierId.isEmpty) ? PulseFormatting.agyTierLabel(tierRaw, tierId: tierId) : ""
        let email = (commandData["email"] as? String) ?? ""

        if let extracted {
            return CLIProbeResult(limits: extracted, tierLabel: tier, email: email, errorKind: .none)
        }
        return CLIProbeResult(limits: nil, tierLabel: tier, email: email, errorKind: .other)
    }

    /// Extracts session, weekly, and scoped model limits from `agy /usage` JSON.
    public static func extractLimits(from data: [String: Any]) -> [LimitWindow]? {
        if data["error"] != nil { return nil }
        if let rawGroups = data["groups"], !(rawGroups is [Any]) { return nil }
        if let rawBuckets = data["buckets"], !(rawBuckets is [Any]) { return nil }

        var groups = (data["groups"] as? [[String: Any]]) ?? []
        if groups.isEmpty, let flatBuckets = data["buckets"] as? [[String: Any]], !flatBuckets.isEmpty {
            groups = [["displayName": "Gemini", "buckets": flatBuckets]]
        }
        if groups.isEmpty { return [] }

        let geminiIndex = groups.firstIndex { g in
            let name = ((g["displayName"] as? String) ?? (g["name"] as? String) ?? "").lowercased()
            return name.contains("gemini")
        }

        var limits: [LimitWindow] = []
        if let idx = geminiIndex {
            let gemini = groups[idx]
            if let rawB = gemini["buckets"], !(rawB is [Any]) { return nil }
            let buckets = (gemini["buckets"] as? [[String: Any]]) ?? []
            var sessionBucket: [String: Any]?
            var weeklyBucket: [String: Any]?
            for bucket in buckets {
                guard usedFraction(bucket) != nil else { continue }
                let window = ((bucket["window"] as? String) ?? "").lowercased()
                let bucketId = ((bucket["bucketId"] as? String) ?? (bucket["id"] as? String) ?? "").lowercased()
                let name = ((bucket["displayName"] as? String) ?? (bucket["name"] as? String) ?? "").lowercased()
                if window == "5h" || bucketId.contains("5h") || name.contains("five") {
                    sessionBucket = bucket
                } else if window == "weekly" || bucketId.contains("weekly") || name.contains("week") {
                    weeklyBucket = bucket
                }
            }
            if let s = sessionBucket, let pct = usedFraction(s) {
                limits.append(LimitWindow(label: "Session (5-hour)", title: "Session", percent: pct, resetsAt: resetISO(s)))
            }
            if let w = weeklyBucket, let pct = usedFraction(w) {
                limits.append(LimitWindow(label: "Weekly (7-day)", title: "Weekly", percent: pct, resetsAt: resetISO(w)))
            }
        }

        for (idx, group) in groups.enumerated() where idx != geminiIndex {
            let groupName = ((group["displayName"] as? String) ?? (group["name"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let short = groupName.lowercased().contains("claude") ? "Claude/GPT" : (groupName.isEmpty ? "3P" : groupName)
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for bucket in buckets {
                if let pct = usedFraction(bucket), pct > 0 {
                    let isWeek = ((bucket["window"] as? String) ?? "").lowercased().contains("week")
                    let title = "\(short) \(isWeek ? "Weekly" : "Session")"
                    limits.append(LimitWindow(label: title, title: title, percent: pct, resetsAt: resetISO(bucket)))
                }
            }
        }
        return limits
    }

    private static func usedFraction(_ bucket: [String: Any]) -> Double? {
        if (bucket["disabled"] as? Bool) == true { return nil }
        let remAny = bucket["remainingFraction"] ?? bucket["remaining_fraction"]
        let amtAny = bucket["remainingAmount"] ?? bucket["remaining_amount"]
        if remAny == nil && amtAny != nil {
            if let amtAny, PulseFormatting.isJSONBoolean(amtAny) { return nil }
            if let i = amtAny as? Int, i == 0 { return 1.0 }
            if let s = amtAny as? String, s == "0" { return 1.0 }
            return nil
        }
        if remAny == nil && !resetISO(bucket).isEmpty {
            return 1.0
        }
        guard let remAny, !PulseFormatting.isJSONBoolean(remAny) else { return nil }
        let rem: Double?
        if let d = remAny as? Double { rem = d }
        else if let i = remAny as? Int { rem = Double(i) }
        else if let s = remAny as? String { rem = Double(s) }
        else { rem = nil }
        guard let r = rem, r.isFinite else { return nil }
        return ((max(0.0, min(1.0, 1.0 - r))) * 10000.0).rounded() / 10000.0
    }

    private static func resetISO(_ bucket: [String: Any]) -> String {
        guard let date = PulseFormatting.parseTimestamp(bucket["resetTime"] ?? bucket["reset_time"]) else { return "" }
        return PulseFormatting.iso8601Now(date)
    }

    // MARK: - Local Stats Scanner

    public func scanLocalStats(referenceDate: Date = Date()) -> LocalStatsAccumulator {
        let stats = LocalStatsAccumulator(referenceDate: referenceDate)

        // 1. Conversation summaries (SQLite read-only)
        let summaries = readConversationSummaries()
        var parents: [String: String] = [:]
        for item in summaries where !item.parentId.isEmpty {
            parents[item.id] = item.parentId
        }
        func rootSession(_ convId: String) -> String {
            var cur = convId
            var seen: Set<String> = []
            while let p = parents[cur], !seen.contains(cur) {
                seen.insert(cur)
                cur = p
            }
            return cur
        }

        // 2. history.jsonl prompts
        let historyFile = appRoot.appendingPathComponent("history.jsonl")
        if let content = try? String(contentsOf: historyFile, encoding: .utf8) {
            for line in content.split(whereSeparator: \.isNewline) {
                guard let data = line.data(using: .utf8),
                      let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let date = PulseFormatting.parseTimestamp(entry["timestamp"]) else { continue }
                let day = PulseFormatting.localDateString(date)
                let conv = (entry["conversationId"] as? String)
                    ?? (entry["conversation_id"] as? String)
                    ?? (entry["sessionId"] as? String)
                stats.addPrompts(day: day, session: conv.map(rootSession), count: 1)
            }
        }

        // 3. Conversations touched today or historically
        for item in summaries {
            let day: String? = item.lastModified.map { PulseFormatting.localDateString($0) }
            stats.addPrompts(day: day == stats.todayKey ? stats.todayKey : nil, session: rootSession(item.id), count: 0)
        }

        // 4. Transcript logs: ~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl
        var foundTranscriptTokens = false
        let brainDir = appRoot.appendingPathComponent("brain", isDirectory: true)
        if let convDirs = try? FileManager.default.contentsOfDirectory(at: brainDir, includingPropertiesForKeys: nil) {
            for dir in convDirs {
                let transcript = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard let content = try? String(contentsOf: transcript, encoding: .utf8) else { continue }
                var currentModel = ""
                for line in content.split(whereSeparator: \.isNewline) {
                    guard let data = line.data(using: .utf8),
                          let step = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if let m = extractStepModel(step), !m.isEmpty {
                        currentModel = m
                    } else if let sel = extractSelectedModel(step), !sel.isEmpty {
                        currentModel = sel
                    }
                    guard let tokens = extractStepTokens(step),
                          tokens.input + tokens.output + tokens.cacheRead + tokens.cacheWrite > 0 else { continue }
                    foundTranscriptTokens = true
                    let day: String? = PulseFormatting.parseTimestamp(step["created_at"] ?? step["timestamp"])
                        .map { PulseFormatting.localDateString($0) }
                    stats.addTokens(
                        day: day,
                        session: nil,
                        model: currentModel.isEmpty ? "gemini" : currentModel,
                        input: tokens.input,
                        output: tokens.output,
                        cacheRead: tokens.cacheRead,
                        cacheWrite: tokens.cacheWrite
                    )
                }
            }
        }

        // 5. Fallback / supplemental: SQLite conversation DBs `conversations/*.db` (`gen_metadata` protobuf blobs)
        if !foundTranscriptTokens {
            scanConversationDatabases(into: stats)
        }

        return stats
    }

    private struct SummaryRow {
        let id: String
        let lastModified: Date?
        let parentId: String
    }

    private func readConversationSummaries() -> [SummaryRow] {
        let dbURL = appRoot.appendingPathComponent("conversation_summaries.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        var hasParent = false
        var pragmaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(conversation_summaries)", -1, &pragmaStmt, nil) == SQLITE_OK {
            while sqlite3_step(pragmaStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(pragmaStmt, 1), String(cString: cStr) == "parent_conversation_id" {
                    hasParent = true
                }
            }
            sqlite3_finalize(pragmaStmt)
        }

        let query = hasParent
            ? "SELECT conversation_id, last_modified_time, parent_conversation_id FROM conversation_summaries"
            : "SELECT conversation_id, last_modified_time, NULL FROM conversation_summaries"

        var rows: [SummaryRow] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idC = sqlite3_column_text(stmt, 0) else { continue }
                let id = String(cString: idC)
                let modDate: Date?
                switch sqlite3_column_type(stmt, 1) {
                case SQLITE_INTEGER:
                    modDate = PulseFormatting.parseTimestamp(Int(sqlite3_column_int64(stmt, 1)))
                case SQLITE_FLOAT:
                    modDate = PulseFormatting.parseTimestamp(sqlite3_column_double(stmt, 1))
                case SQLITE_TEXT:
                    if let t = sqlite3_column_text(stmt, 1) {
                        modDate = PulseFormatting.parseTimestamp(String(cString: t))
                    } else { modDate = nil }
                default:
                    modDate = nil
                }
                let parentId = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                rows.append(SummaryRow(id: id, lastModified: modDate, parentId: parentId))
            }
            sqlite3_finalize(stmt)
        }
        return rows
    }

    private func scanConversationDatabases(into stats: LocalStatsAccumulator) {
        let convDir = appRoot.appendingPathComponent("conversations", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: convDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }

        for dbURL in files where dbURL.pathExtension == "db" {
            let mtimeDate = (try? dbURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            let fallbackDay = mtimeDate.map { PulseFormatting.localDateString($0) }
            let sessionId = dbURL.deletingPathExtension().lastPathComponent

            var db: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }

            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT data FROM gen_metadata", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let bytesCount = Int(sqlite3_column_bytes(stmt, 0))
                    guard bytesCount > 0, let rawPtr = sqlite3_column_blob(stmt, 0) else { continue }
                    let blob = Data(bytes: rawPtr, count: bytesCount)
                    if let parsed = Self.decodeModelUsageProtobuf(blob) {
                        stats.addTokens(
                            day: fallbackDay,
                            session: sessionId,
                            model: parsed.model.isEmpty ? "gemini" : parsed.model,
                            input: parsed.input,
                            output: parsed.output,
                            cacheRead: parsed.cacheRead,
                            cacheWrite: parsed.cacheWrite
                        )
                    }
                }
                sqlite3_finalize(stmt)
            }
        }
    }

    /// Lightweight native Protobuf wire decoder for Antigravity `ModelUsageStats` blob:
    /// Field 1 (nested msg -> subfield 19 string): model name
    /// Field 2 (varint): input tokens
    /// Field 3 (varint): output tokens
    /// Field 4 (varint): cache write tokens
    /// Field 5 (varint): cache read tokens
    public static func decodeModelUsageProtobuf(_ data: Data) -> (model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int)? {
        var idx = 0
        var model = ""
        var input = 0
        var output = 0
        var cacheWrite = 0
        var cacheRead = 0

        func readVarint(_ bytes: Data, _ pos: inout Int) -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while pos < bytes.count && shift < 64 {
                let b = bytes[pos]
                pos += 1
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 { return result }
                shift += 7
            }
            return nil
        }

        func extractModelSubfield(_ sub: Data) -> String {
            var p = 0
            while p < sub.count {
                guard let tag = readVarint(sub, &p) else { break }
                let field = tag >> 3
                let wire = tag & 0x7
                switch wire {
                case 0:
                    _ = readVarint(sub, &p)
                case 1:
                    p += 8
                case 2:
                    guard let len = readVarint(sub, &p), p + Int(len) <= sub.count else { return "" }
                    let slice = sub.subdata(in: p..<(p + Int(len)))
                    p += Int(len)
                    if field == 19, let s = String(data: slice, encoding: .utf8), !s.isEmpty {
                        return s
                    }
                case 5:
                    p += 4
                default:
                    return ""
                }
            }
            return ""
        }

        while idx < data.count {
            guard let tag = readVarint(data, &idx) else { break }
            let field = tag >> 3
            let wire = tag & 0x7
            switch wire {
            case 0:
                guard let v = readVarint(data, &idx) else { break }
                let count = Int(min(v, UInt64(Int.max)))
                switch field {
                case 2: input = count
                case 3: output = count
                case 4: cacheWrite = count
                case 5: cacheRead = count
                default: break
                }
            case 1:
                idx += 8
            case 2:
                guard let len = readVarint(data, &idx), idx + Int(len) <= data.count else { break }
                let slice = data.subdata(in: idx..<(idx + Int(len)))
                idx += Int(len)
                if field == 1 {
                    let subModel = extractModelSubfield(slice)
                    if !subModel.isEmpty {
                        model = normalizeModelKey(subModel)
                    } else if let direct = String(data: slice, encoding: .utf8),
                              direct.allSatisfy({ $0.isASCII && !$0.isNewline }),
                              direct.count > 2 {
                        model = normalizeModelKey(direct)
                    }
                }
            case 5:
                idx += 4
            default:
                return nil
            }
        }

        let total = input + output + cacheRead + cacheWrite
        guard total > 0 else { return nil }
        return (model, input, output, cacheRead, cacheWrite)
    }

    private func extractStepTokens(_ step: [String: Any]) -> (input: Int, output: Int, cacheRead: Int, cacheWrite: Int)? {
        let sources: [[String: Any]] = (step["usage"] as? [String: Any]).map { [$0, step] } ?? [step]
        for src in sources {
            if src["prompt_token_count"] != nil || src["candidates_token_count"] != nil {
                let prompt = intToken(src["prompt_token_count"])
                let cached = min(prompt, intToken(src["cached_content_token_count"]))
                let output = intToken(src["candidates_token_count"]) + intToken(src["thoughts_token_count"])
                return (max(0, prompt - cached), output, cached, 0)
            }
            if src["input_tokens"] != nil || src["output_tokens"] != nil || src["cache_read_tokens"] != nil || src["cache_write_tokens"] != nil {
                return (
                    intToken(src["input_tokens"]),
                    intToken(src["output_tokens"]),
                    intToken(src["cache_read_tokens"]),
                    intToken(src["cache_write_tokens"])
                )
            }
        }
        return nil
    }

    private func extractStepModel(_ step: [String: Any]) -> String? {
        for key in ["model", "model_name", "model_id"] {
            if let s = step[key] as? String {
                let normalized = Self.normalizeModelKey(s)
                if !normalized.isEmpty { return normalized }
            }
        }
        return nil
    }

    private func extractSelectedModel(_ step: [String: Any]) -> String? {
        guard let content = step["content"] as? String, content.contains("Model Selection") else { return nil }
        let pattern = #"Model Selection` (?:from .+? )?to (.+?)\.(?:\s|$|<)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
              let range = Range(match.range(at: 1), in: content) else {
            return nil
        }
        return Self.normalizeModelKey(String(content[range]))
    }

    public static func normalizeModelKey(_ name: String) -> String {
        let stripped = name
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let dashed = stripped.replacingOccurrences(of: #"[\s_]+"#, with: "-", options: .regularExpression)
        let collapsed = dashed.replacingOccurrences(of: #"-+"#, with: "-", options: .regularExpression)
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private func intToken(_ val: Any?) -> Int {
        if let i = val as? Int { return max(0, i) }
        if let d = val as? Double, d.isFinite { return max(0, Int(d)) }
        if let s = val as? String, let i = Int(s) { return max(0, i) }
        return 0
    }
}
