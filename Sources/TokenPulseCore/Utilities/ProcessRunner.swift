import Foundation
import Security

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
}

public struct HTTPJSONResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let data: Data
    public let transportError: Bool
    public let errorDescription: String?
}

public enum ProcessRunner {
    public static func defaultSearchPaths() -> [String] {
        let home = PulsePaths.homeDirectory.path
        var paths = [
            "\(home)/.local/bin",
            "\(home)/.gemini/antigravity-cli/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":").map(String.init) where !dir.isEmpty && !paths.contains(dir) {
                paths.append(dir)
            }
        }
        return paths
    }

    public static func findExecutable(named name: String) -> String? {
        let fm = FileManager.default
        for dir in defaultSearchPaths() {
            let candidate = (dir as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue, fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Whether a CLI is on this Mac. Apps don't get the shell's PATH, so this also looks where
    /// the vendors' installers and the common Node managers put commands.
    public static func isInstalled(_ name: String, home: String = PulsePaths.homeDirectory.path) -> Bool {
        if findExecutable(named: name) != nil { return true }
        let fm = FileManager.default
        var folders = [".local/bin", ".grok/bin", ".kimi-code/bin", ".npm-global/bin", ".bun/bin", ".volta/bin", ".local/share/mise/shims", ".asdf/shims"]
            .map { "\(home)/\($0)" }
        let nvm = "\(home)/.nvm/versions/node"
        folders += ((try? fm.contentsOfDirectory(atPath: nvm)) ?? []).map { "\(nvm)/\($0)/bin" }
        return folders.contains { fm.isExecutableFile(atPath: "\($0)/\(name)") }
    }

    public static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 20
    ) -> CommandResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        var env = environment ?? ProcessInfo.processInfo.environment
        let searchPath = defaultSearchPaths().joined(separator: ":")
        env["PATH"] = searchPath
        proc.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let outBox = LockedDataBox()
        let errBox = LockedDataBox()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { outBox.append(chunk) }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { errBox.append(chunk) }
        }

        let sema = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sema.signal() }

        do {
            try proc.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return CommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        let waitResult = sema.wait(timeout: .now() + timeout)
        let timedOut = (waitResult == .timedOut)
        if timedOut {
            proc.terminate()
            _ = sema.wait(timeout: .now() + 1.0)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
                _ = sema.wait(timeout: .now() + 0.5)
            }
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if !remainingOut.isEmpty { outBox.append(remainingOut) }
        if !remainingErr.isEmpty { errBox.append(remainingErr) }

        return CommandResult(
            exitCode: timedOut ? -1 : proc.terminationStatus,
            stdout: String(data: outBox.snapshot(), encoding: .utf8) ?? "",
            stderr: String(data: errBox.snapshot(), encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }

    /// Reads a generic password from macOS Keychain via SecItemCopyMatching only (no duplicate `/usr/bin/security` popup).
    public static func readKeychainPassword(service: String, account: String? = nil) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let account, !account.isEmpty {
            query[kSecAttrAccount as String] = account
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8), !str.isEmpty {
            return str
        }
        return nil
    }

    public static func httpGET(url: URL, headers: [String: String], timeout: TimeInterval = 10) -> HTTPJSONResponse {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let sema = DispatchSemaphore(value: 0)
        let resultBox = LockedBox<HTTPJSONResponse?>(nil)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)

        let task = session.dataTask(with: req) { data, response, error in
            defer {
                session.finishTasksAndInvalidate()
                sema.signal()
            }
            if let error {
                resultBox.set(HTTPJSONResponse(
                    statusCode: 0,
                    headers: [:],
                    data: Data(),
                    transportError: true,
                    errorDescription: error.localizedDescription
                ))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                resultBox.set(HTTPJSONResponse(
                    statusCode: 0,
                    headers: [:],
                    data: data ?? Data(),
                    transportError: true,
                    errorDescription: "Invalid HTTP response"
                ))
                return
            }
            var loweredHeaders: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                loweredHeaders[String(describing: k).lowercased()] = String(describing: v)
            }
            resultBox.set(HTTPJSONResponse(
                statusCode: http.statusCode,
                headers: loweredHeaders,
                data: data ?? Data(),
                transportError: false,
                errorDescription: nil
            ))
        }
        task.resume()
        _ = sema.wait(timeout: .now() + timeout + 2)
        return resultBox.get() ?? HTTPJSONResponse(
            statusCode: 0,
            headers: [:],
            data: Data(),
            transportError: true,
            errorDescription: "Request timed out"
        )
    }
}

final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        let copy = data
        lock.unlock()
        return copy
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ initial: T) { self.value = initial }

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T {
        lock.lock()
        let v = value
        lock.unlock()
        return v
    }
}
