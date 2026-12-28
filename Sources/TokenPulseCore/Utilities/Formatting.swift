import Foundation

public enum PulseFormatting {
    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func iso8601Now(_ date: Date = Date()) -> String {
        isoStandard.string(from: date)
    }

    public static func parseISO8601(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let d = isoWithFractional.date(from: trimmed) { return d }
        if let d = isoStandard.date(from: trimmed) { return d }
        // Handle microsecond precision (+00:00 with 6 fractional digits)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        for fmt in [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss'Z'"
        ] {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }

    /// Returns `true` only for real booleans (`true`/`false` or JSON `CFBoolean`),
    /// avoiding Foundation `NSNumber` bridging where numeric `0` and `1` match `is Bool`.
    public static func isJSONBoolean(_ value: Any) -> Bool {
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        return value is Bool
    }

    /// Parses either epoch seconds, epoch milliseconds, or ISO 8601 timestamp string.
    public static func parseTimestamp(_ any: Any?) -> Date? {
        guard let any else { return nil }
        if let num = any as? Double {
            guard num.isFinite, num > 0 else { return nil }
            let seconds = num > 1e12 ? num / 1000.0 : num
            let d = Date(timeIntervalSince1970: seconds)
            return isPlausibleDate(d) ? d : nil
        }
        if let num = any as? Int {
            guard num > 0 else { return nil }
            let seconds = Double(num) > 1e12 ? Double(num) / 1000.0 : Double(num)
            let d = Date(timeIntervalSince1970: seconds)
            return isPlausibleDate(d) ? d : nil
        }
        if let str = any as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            if let num = Double(trimmed), num.isFinite, num > 0 {
                let seconds = num > 1e12 ? num / 1000.0 : num
                let d = Date(timeIntervalSince1970: seconds)
                return isPlausibleDate(d) ? d : nil
            }
            if let d = parseISO8601(trimmed), isPlausibleDate(d) {
                return d
            }
        }
        return nil
    }

    private static func isPlausibleDate(_ date: Date) -> Bool {
        let year = Calendar.current.component(.year, from: date)
        return year >= 2000 && year <= 2100
    }

    public static func localDateString(_ date: Date = Date()) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    public static func recentLocalDateStrings(days: Int = 7, referenceDate: Date = Date()) -> [String] {
        let cal = Calendar.current
        let count = max(1, days)
        return (0..<count).reversed().compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: referenceDate).map { localDateString($0) }
        }
    }

    public static func weekdayName(forDateString raw: String, locale: Locale = Locale(identifier: "en_US")) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        guard let date = df.date(from: raw) else { return raw }
        let out = DateFormatter()
        out.locale = locale
        out.dateFormat = "EEEE"
        return out.string(from: date).capitalized
    }

    public static func shortDayLabel(forDateString raw: String, locale: Locale = Locale(identifier: "en_US")) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        guard let date = df.date(from: raw) else { return raw }
        let out = DateFormatter()
        out.locale = locale
        out.dateFormat = "EEE d"
        return out.string(from: date).replacingOccurrences(of: ".", with: "").capitalized
    }

    /// Formats token counts with K / M / B suffixes.
    public static func formatTokenCount(_ count: Int) -> String {
        let n = Double(max(0, count))
        if n >= 1e9 { return String(format: "%.1fB", n / 1e9) }
        if n >= 1e6 { return String(format: "%.1fM", n / 1e6) }
        if n >= 1e3 { return String(format: "%.1fK", n / 1e3) }
        return "\(max(0, count))"
    }

    /// Formats countdown durations: "3d 3h", "4h 9m", "42m", "now" / "agora".
    public static func formatDuration(seconds: TimeInterval, l10n: L10n? = nil) -> String {
        guard seconds > 0 else { return l10n?.durationNow ?? "now" }
        let totalMinutes = Int(floor(seconds / 60.0))
        let totalHours = totalMinutes / 60
        let days = totalHours / 24
        if days > 0 {
            return "\(days)d \(totalHours % 24)h"
        }
        if totalHours > 0 {
            return "\(totalHours)h \(totalMinutes % 60)m"
        }
        return "\(max(1, totalMinutes))m"
    }

    /// Normalizes window label to Session / Weekly / Monthly.
    public static func windowTitle(_ label: String) -> String {
        let text = label.lowercased()
        if text.contains("month") || text.contains("30-day") { return "Monthly" }
        if text.contains("week") || text.contains("7-day") || text.contains("seven") { return "Weekly" }
        if text.contains("session") || text.contains("hour") || text.range(of: #"\d+\s*-?\s*[hm]\b"#, options: .regularExpression) != nil {
            return "Session"
        }
        let stripped = label.replacingOccurrences(of: #"\s*\(.*\)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? "Limit" : stripped
    }

    /// Splits model-scoped window titles: splits "Opus Weekly" -> ("Opus", "Weekly").
    public static func scopedPart(_ title: String) -> (model: String, window: String)? {
        for suffix in [" Session", " Weekly", " Monthly"] {
            if title.hasSuffix(suffix) {
                let model = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !model.isEmpty {
                    return (model: model, window: suffix.trimmingCharacters(in: .whitespaces))
                }
            }
        }
        return nil
    }

    /// Formats model identifiers into readable display names.
    public static func friendlyModelName(_ id: String) -> String {
        guard !id.isEmpty else { return "Unknown" }
        var name = id
        if name.hasPrefix("claude-") {
            name = String(name.dropFirst("claude-".count))
        }
        name = name.replacingOccurrences(of: #"-\d{8}$"#, with: "", options: .regularExpression)
        let parts = name.split(separator: "-").map(String.init)
        var words: [String] = []
        var version: [String] = []

        func formatWord(_ w: String) -> String {
            switch w.lowercased() {
            case "gpt": return "GPT"
            case "deepseek": return "DeepSeek"
            case "agy": return "Antigravity"
            default:
                guard let first = w.first else { return w }
                return first.uppercased() + w.dropFirst()
            }
        }

        for part in parts where !part.isEmpty {
            if let first = part.first, first.isNumber {
                version.append(part)
                continue
            }
            if !version.isEmpty {
                words.append(version.joined(separator: "."))
                version.removeAll()
            }
            words.append(formatWord(part))
        }
        if !version.isEmpty {
            words.append(version.joined(separator: "."))
        }
        return words.isEmpty ? "Unknown" : words.joined(separator: " ")
    }

    /// Formats Claude subscription and rate-limit multiplier tier label.
    public static func claudePlanLabel(tier: String, subscription: String) -> String {
        let plan: String = {
            guard let first = subscription.first else { return "" }
            return first.uppercased() + subscription.dropFirst()
        }()
        if let range = tier.range(of: #"max_(\d+x)"#, options: [.regularExpression, .caseInsensitive]) {
            let match = String(tier[range])
            let mult = match.replacingOccurrences(of: "max_", with: "", options: .caseInsensitive)
            return (plan.isEmpty ? "Max" : plan) + " " + mult
        }
        return plan
    }

    /// Maps Codex wire plan types to human-readable labels.
    public static func codexPlanName(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let table: [String: String] = [
            "free": "Free",
            "go": "Go",
            "plus": "Plus",
            "pro": "Pro 200",
            "prolite": "Pro 100",
            "promax": "Pro 500",
            "team": "Business",
            "self_serve_business_usage_based": "Business",
            "self_serve_business_prolite": "Business Premium",
            "business": "Enterprise",
            "enterprise_cbp_automation": "Enterprise (Automation)",
            "enterprise_cbp_usage_based": "Enterprise",
            "ent26": "Enterprise",
            "enterprise": "Enterprise",
            "edu": "Edu",
            "edu_plus": "Edu Plus",
            "edu_pro": "Edu Pro"
        ]
        if let mapped = table[key] { return mapped }
        guard !key.isEmpty else { return "" }
        return key.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Normalizes Antigravity tier labels.
    public static func agyTierLabel(_ name: String, tierId: String = "") -> String {
        let lowerName = name.lowercased()
        let lowerId = tierId.lowercased()
        for word in ["ultra", "pro", "free"] {
            if lowerId.contains(word) || lowerName.contains(word) {
                return word.capitalized
            }
        }
        if lowerName.hasPrefix("google ai ") {
            return String(name.dropFirst(10)).trimmingCharacters(in: .whitespaces)
        }
        if !name.isEmpty { return name }
        return tierId.replacingOccurrences(of: "-tier", with: "").capitalized
    }

    /// Decodes the payload dictionary of an unverified JWT (display-only: email/plan).
    public static func decodeJWTClaims(_ token: String?) -> [String: Any] {
        guard let token, !token.isEmpty else { return [:] }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return json
    }

    /// Builds rotating hero summary phrases for the rotating hero summary line.
    public static func summaryPhrases(from records: [UsageRecord], l10n: L10n = L10n(preference: .en)) -> [String] {
        var week = 0
        var today = 0
        var prompts = 0
        var sessions = 0
        var byDay: [String: Int] = [:]
        var byModel: [String: Int] = [:]

        for p in records {
            for d in p.recentDays {
                week += d.messageCount
                byDay[d.date, default: 0] += d.messageCount
            }
            today += p.todayTotalTokens
            if p.hasPromptStats {
                prompts += p.todayPrompts
                sessions += p.todaySessions
            }
            for (modelId, bucket) in p.modelUsage {
                let total = bucket.totalTokens
                if total > 0 {
                    let friendly = friendlyModelName(modelId)
                    byModel[friendly, default: 0] += total
                }
            }
        }

        var phrases: [String] = []
        if week > 0 { phrases.append(l10n.tokensThisWeek(formatTokenCount(week))) }
        if today > 0 { phrases.append(l10n.tokensToday(formatTokenCount(today))) }
        if let top = byModel.max(by: { $0.value < $1.value }), top.value > 0 {
            phrases.append(l10n.mostlyModel(top.key))
        }
        if let busiest = byDay.max(by: { $0.value < $1.value }), busiest.value > 0 {
            phrases.append(l10n.busiestDay(weekdayName(forDateString: busiest.key, locale: l10n.locale)))
        }
        if prompts > 0 {
            phrases.append(l10n.promptsToday(prompts))
        }
        if sessions > 0 {
            phrases.append(l10n.sessionsToday(sessions))
        }
        return phrases
    }
}
