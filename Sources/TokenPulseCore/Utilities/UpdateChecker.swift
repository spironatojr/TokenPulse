import Foundation

/// Looks up the latest published GitHub release so the app can tell the user when a newer version exists.
/// It only reads public release metadata and never downloads or installs anything.
public enum UpdateChecker {
    public static let latestReleaseEndpoint = URL(string: "https://api.github.com/repos/spironatojr/TokenPulse/releases/latest")!
    public static let downloadPage = URL(string: "https://github.com/spironatojr/TokenPulse/releases/latest")!
    public static let checkInterval: TimeInterval = 24 * 3600

    /// Parses "0.9.1" or "v0.9.1". Anything other than three plain numbers is rejected.
    public static func parseVersion(_ raw: String) -> [Int]? {
        let trimmed = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        return numbers
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = parseVersion(candidate), let b = parseVersion(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    /// Returns the normalized version ("0.9.1") from a GitHub `releases/latest` payload.
    public static func latestVersion(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let parts = parseVersion(tag) else { return nil }
        return parts.map(String.init).joined(separator: ".")
    }

    /// A last-check date in the future (clock changes) counts as due, so checks can never get stuck.
    public static func isDue(lastCheckedAt: Double, now: Date = Date()) -> Bool {
        let elapsed = now.timeIntervalSince1970 - lastCheckedAt
        return elapsed < 0 || elapsed >= checkInterval
    }

    /// Blocking request; call it off the main thread. Returns nil on any failure.
    public static func fetchLatestVersion() -> String? {
        let response = ProcessRunner.httpGET(
            url: latestReleaseEndpoint,
            headers: ["Accept": "application/vnd.github+json", "User-Agent": "TokenPulse"]
        )
        guard !response.transportError, response.statusCode == 200 else { return nil }
        return latestVersion(from: response.data)
    }
}
