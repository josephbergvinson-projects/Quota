import Darwin
import Foundation
import Security

/// Reads the current personal Antigravity CLI account. The CLI owns sign-in.
public struct AntigravityUsageProvider: UsageProvider {
    public let dataSourceKind: UsageDataSourceKind = .antigravity
    private let readUsage: @Sendable () async throws -> (email: String, data: Data)

    public init() {
        readUsage = {
            let url = try await AntigravityCLI.executable()
            return try await AntigravityCLI.query { arguments in
                try await AntigravityCLI.run(url, arguments: arguments, timeout: .seconds(15))
            }
        }
    }

    init(command: @escaping @Sendable ([String]) async throws -> Data) {
        readUsage = { try await AntigravityCLI.query(command: command) }
    }

    /// Explicit user action only. The CLI opens the browser and owns the resulting session.
    public static func signIn() async throws {
        let url = try await AntigravityCLI.executable()
        try await AntigravityCLI.signIn { arguments in
            try await AntigravityCLI.run(url, arguments: arguments, timeout: .seconds(180))
        }
    }

    public func fetchUsage(
        for account: ConnectedAccount,
        credential: ProviderCredential?,
        now: Date
    ) async throws -> ProviderFetchResult {
        guard account.kind == .antigravity else { throw ProviderError.unsupportedAccount }
        try Task.checkCancellation()
        let (email, data) = try await AntigravityCLI.retryRead(readUsage)
        try Task.checkCancellation()
        let windows = try Self.quotaWindows(from: data)
        let nextReset = windows.compactMap(\.resetsAt).filter { $0 > now }.min()
        // The top-level usage counters measure this command, not the subscription.
        let unavailable = UnavailableMetric(
            reason: .notExposedByProvider,
            detail: "Antigravity CLI does not report this metric with account quotas."
        )
        return ProviderFetchResult(
            snapshot: UsageSnapshot(
                accountID: account.id,
                capturedAt: now,
                source: .antigravity,
                reportingPeriod: nil,
                allowance: .unavailable(unavailable),
                quotaWindows: .available(windows),
                resetAt: nextReset.map(Metric.available) ?? .unavailable(
                    UnavailableMetric(reason: .notReturned, detail: "Antigravity reported no upcoming reset.")
                ),
                bankedResetCredits: .unavailable(unavailable),
                totalTokens: .unavailable(unavailable),
                inputTokens: .unavailable(unavailable),
                cachedInputTokens: .unavailable(unavailable),
                outputTokens: .unavailable(unavailable),
                requests: .unavailable(unavailable),
                costUSD: .unavailable(unavailable),
                modelUsage: .unavailable(unavailable),
                dailyUsage: .unavailable(unavailable)
            ),
            providerAccountLabel: email,
            providerIdentityKey: "email:\(email.lowercased())"
        )
    }

    private struct Report: Decodable {
        let status: String
        let numTurns: Int?
        let command: Command

        struct Command: Decodable {
            let name: String
            let data: Quotas
        }

        struct Quotas: Decodable {
            let groups: [Group]
        }

        struct Group: Decodable {
            let buckets: [Bucket]
        }

        struct Bucket: Decodable {
            let id: String
            let window: String?
            let disabled: Bool?
            let remainingFraction: Double?
            let resetTime: String?
        }
    }

    static func quotaWindows(from data: Data) throws -> [QuotaWindow] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard
            let report = try? decoder.decode(Report.self, from: data),
            report.status == "SUCCESS", report.command.name == "usage",
            report.numTurns == nil || report.numTurns == 0
        else { throw ProviderError.invalidResponse }

        let buckets = report.command.data.groups.flatMap(\.buckets)
        let supported = [
            ("gemini-5h", "5h", "5-hour limit · Gemini", 300),
            ("gemini-weekly", "weekly", "7-day limit · Gemini", 10_080),
            ("3p-5h", "5h", "5-hour limit · Claude and GPT", 300),
            ("3p-weekly", "weekly", "7-day limit · Claude and GPT", 10_080)
        ]
        var windows: [QuotaWindow] = []
        for (id, window, label, minutes) in supported {
            let matches = buckets.filter { $0.id == id }
            guard matches.count <= 1 else { throw ProviderError.invalidResponse }
            // Disabled 5-hour buckets can retain a positive fraction after weekly exhaustion.
            guard let bucket = matches.first, bucket.disabled != true else { continue }
            guard
                bucket.window == window,
                let fraction = bucket.remainingFraction, (0...1).contains(fraction)
            else { throw ProviderError.invalidResponse }

            let reset = try bucket.resetTime.map { text in
                let format = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
                guard let date = try? format.parse(text) else { throw ProviderError.invalidResponse }
                return date
            }
            // agy uses the Unix epoch for an unused window without a running reset clock.
            let isPlaceholder = reset?.timeIntervalSince1970 == 0
            windows.append(try QuotaWindow(
                identifier: id,
                name: label,
                usedPercent: (1 - fraction) * 100,
                resetsAt: isPlaceholder ? nil : reset,
                durationMinutes: minutes,
                activation: isPlaceholder && fraction == 1 ? .startsOnFirstUse : nil
            ))
        }
        guard !windows.isEmpty else { throw AntigravityCLI.Failure.noQuotas }
        return windows
    }
}

enum AntigravityCLI {
    enum Failure: LocalizedError {
        case missing, incompatible, commandFailed, timedOut, outputTooLarge, noQuotas
        case missingIdentity, accountChanged, signedOut, signInFailed, signInTimedOut

        var errorDescription: String? {
            switch self {
            case .missing:
                "Install the Google-signed Antigravity CLI (agy) and sign in with your personal Google account."
            case .incompatible:
                "Update Antigravity CLI to version 1.5.30 or later to verify your sign-in and read quotas."
            case .commandFailed:
                "Antigravity couldn’t read your limits. Try Refresh again or check agy usage in Terminal."
            case .timedOut:
                "Antigravity CLI took too long to respond. Try again in a moment."
            case .outputTooLarge:
                "Antigravity CLI returned more data than expected."
            case .noQuotas:
                "Antigravity reported no supported account quotas. Check your personal Google sign-in in agy."
            case .signedOut:
                "Antigravity is signed out. Sign in with your personal Google account."
            case .signInFailed:
                "Antigravity couldn’t complete sign-in. Try again or run agy login in Terminal."
            case .signInTimedOut:
                "Antigravity sign-in timed out. Try Reconnect Antigravity again."
            case .missingIdentity:
                "Antigravity couldn’t verify a personal Google account. Check your sign-in in the CLI."
            case .accountChanged:
                "The signed-in Antigravity account changed during refresh. Check the account and try again."
            }
        }
    }

    // Retry the entire read so both identity checks surround the same quota response.
    static func retryRead<T>(_ read: () async throws -> T) async throws -> T {
        do {
            return try await read()
        } catch Failure.timedOut {
            try Task.checkCancellation()
            return try await read()
        }
    }

    static func signIn(command: @Sendable ([String]) async throws -> Data) async throws {
        do {
            _ = try await command(["login"])
        } catch Failure.timedOut {
            throw Failure.signInTimedOut
        } catch is Failure {
            throw Failure.signInFailed
        }
    }

    static func executable() async throws -> URL {
        let manager = FileManager.default
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = [
            manager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin"
        ] + path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        var seen: Set<String> = []
        var foundOlderVersion = false
        for directory in directories {
            try Task.checkCancellation()
            let url = URL(fileURLWithPath: directory).appendingPathComponent("agy").resolvingSymlinksInPath()
            guard
                seen.insert(url.path).inserted, manager.isExecutableFile(atPath: url.path),
                isGoogleCLI(url)
            else { continue }
            // Only use the standalone quota command. Prompt mode can send slash commands to a model.
            let version = try await run(url, arguments: ["--version"], timeout: .seconds(10))
            guard supportsUsage(String(decoding: version, as: UTF8.self)) else {
                foundOlderVersion = true
                continue
            }
            return url
        }
        throw foundOlderVersion ? Failure.incompatible : Failure.missing
    }

    static func query(
        command: @Sendable ([String]) async throws -> Data
    ) async throws -> (email: String, data: Data) {
        func email() async throws -> String {
            let data = try await command(["login", "--status"])
            let status = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = status.wholeMatch(
                of: /Signed in as ([^\s@]+@[^\s@]+) \(Google OAuth\)\./
            ) else { throw Failure.missingIdentity }
            return String(match.1)
        }

        // The quota envelope doesn't identify the account. Never merge a read across a sign-in change.
        let before = try await email()
        let data = try await command(["usage", "--json"])
        guard try await email().lowercased() == before.lowercased() else { throw Failure.accountChanged }
        return (before, data)
    }

    static func supportsUsage(_ text: String) -> Bool {
        guard
            let match = text.firstMatch(of: /(?:^|\s)v?([0-9]+)\.([0-9]+)\.([0-9]+)(?:\s|$)/),
            let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3)
        else { return false }
        return (major, minor, patch) >= (1, 5, 30)
    }

    static func isGoogleCLI(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let identity = #"identifier "cli" and anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV""#
        guard
            SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(identity as CFString, SecCSFlags(), &requirement) == errSecSuccess,
            let requirement
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(), requirement) == errSecSuccess
    }

    static func run(_ url: URL, arguments: [String], timeout: Duration) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let allowed = ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR"]
        process.environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        // Keep update work out of background polling. Normal interactive CLI use is unaffected.
        process.environment?["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        process.environment?["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let reader = output.fileHandleForReading
        defer { try? reader.close() }
        // Nonblocking reads bound both a stalled command and helpers that inherit its stdout.
        let descriptor = reader.fileDescriptor
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) != -1 else { throw Failure.commandFailed }
        do { try process.run() } catch { throw Failure.commandFailed }
        defer {
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var data = Data()
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            // A helper may outlive the CLI with its copy of the write end still open.
            // Observe exit *before* draining so the final write can never be missed.
            let exited = !process.isRunning
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 {
                guard data.count + count <= 256 * 1_024 else { throw Failure.outputTooLarge }
                data.append(contentsOf: buffer.prefix(count))
            } else if count < 0 && errno == EINTR {
                continue
            } else if count < 0 && errno != EAGAIN {
                throw Failure.commandFailed
            } else if exited {
                guard process.terminationReason == .exit else { throw Failure.commandFailed }
                if process.terminationStatus == 1, arguments == ["login", "--status"] {
                    throw Failure.signedOut
                }
                guard process.terminationStatus == 0 else { throw Failure.commandFailed }
                return data
            } else {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}
