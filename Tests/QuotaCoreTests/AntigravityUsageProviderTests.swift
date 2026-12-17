import Foundation
import XCTest
@testable import QuotaCore

final class AntigravityUsageProviderTests: XCTestCase {
    func testRefreshSeparatesBothPoolsAndKeepsIdentityOutOfHistory() async throws {
        let data = Data("""
        {
          "status":"SUCCESS","num_turns":0,"usage":{"total_tokens":0},
          "command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","buckets":[
              {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.12345,"reset_time":"2026-12-17T16:00:00Z"},
              {"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-13T18:00:00.500Z"}
            ]},
            {"name":"Claude and GPT models","buckets":[
              {"id":"3p-weekly","window":"weekly","remaining_fraction":0.02,"reset_time":"2026-12-18T17:00:00Z"},
              {"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
              {"id":"unknown","remaining_amount":3}
            ]}
          ]}}
        }
        """.utf8)
        let provider = AntigravityUsageProvider { arguments in
            switch arguments {
            case ["login", "--status"]: Data("Signed in as Test@example.com (Google OAuth).\n".utf8)
            case ["usage", "--json"]: data
            default: throw ProviderError.unsupportedAccount
            }
        }
        let account = try makeAccount(kind: .antigravity)
        let now = try Date("2026-12-13T15:00:00Z", strategy: .iso8601)
        let result = try await provider.fetchUsage(for: account, credential: nil, now: now)
        let snapshot = result.snapshot
        XCTAssertEqual(snapshot.source, .antigravity)
        XCTAssertEqual(snapshot.accountID, account.id)
        XCTAssertEqual(snapshot.capturedAt, now)
        XCTAssertEqual(result.providerAccountLabel, "Test@example.com")
        XCTAssertEqual(result.providerIdentityKey, "email:test@example.com")
        XCTAssertNil(result.providerPlanLabel)
        let saved = try JSONEncoder().encode(snapshot)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("example.com"))
        XCTAssertEqual(snapshot.totalTokens.unavailability?.reason, .notExposedByProvider)
        XCTAssertEqual(snapshot.costUSD.unavailability?.reason, .notExposedByProvider)
        XCTAssertEqual(snapshot.resetAt.value, now.addingTimeInterval(10_800.5))
        let windows = try XCTUnwrap(snapshot.quotaWindows.value)
        XCTAssertEqual(windows.map(\.identifier), ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"])
        XCTAssertEqual(windows.map(\.durationMinutes), [300, 10_080, 300, 10_080])
        XCTAssertEqual(windows[0].usedPercent, 25)
        XCTAssertEqual(windows[1].usedPercent, 87.655, accuracy: 0.000_001)
        let capacity = UsageAnalytics.capacity(for: account, snapshot: snapshot, now: now)
        XCTAssertEqual(try XCTUnwrap(capacity.remainingFraction), 0.12345, accuracy: 0.000_001)
        XCTAssertEqual(windows[2].activation, .startsOnFirstUse)
        XCTAssertNil(windows[2].resetsAt)
        XCTAssertEqual(windows[3].usedPercent, 98)
        XCTAssertEqual(UsageAnalytics.antigravityThirdPartyRemaining(in: snapshot, now: now), 0.02)
        let afterWeeklyReset = try XCTUnwrap(windows[3].resetsAt)
        XCTAssertEqual(UsageAnalytics.antigravityThirdPartyRemaining(in: snapshot, now: afterWeeklyReset), 1)
    }

    func testDisabledShortQuotaCannotOverrideWeeklyExhaustion() throws {
        let windows = try AntigravityUsageProvider.quotaWindows(from: report("""
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0},
        {"id":"gemini-5h","window":"5h","disabled":true,"remaining_fraction":0.99}
        """))
        XCTAssertEqual(windows.map(\.identifier), ["gemini-weekly"])
        XCTAssertEqual(windows.first?.usedPercent, 100)
        XCTAssertNil(windows.first?.resetsAt)
    }

    func testRejectsMalformedOrUnsupportedQuotaInsteadOfRecordingSuccess() {
        let bucket = #"{"id":"gemini-weekly","window":"weekly","remaining_fraction":1}"#
        for bad in [
            "", "\(bucket),\(bucket)",
            #"{"id":"other","remaining_fraction":1}"#,
            #"{"id":"gemini-weekly","window":"5h","remaining_fraction":1}"#,
            #"{"id":"gemini-weekly","window":"weekly","remaining_fraction":1.1}"#,
            #"{"id":"gemini-weekly","window":"weekly","remaining_fraction":-1}"#,
            #"{"id":"gemini-weekly","window":"weekly","remaining_amount":10}"#,
            #"{"id":"gemini-weekly","window":"weekly","remaining_fraction":1,"reset_time":"bad"}"#
        ] {
            XCTAssertThrowsError(try AntigravityUsageProvider.quotaWindows(from: report(bad)))
        }
        let valid = String(decoding: report(bucket), as: UTF8.self)
        for invalid in [
            valid.replacingOccurrences(of: "SUCCESS", with: "ERROR"),
            valid.replacingOccurrences(of: "usage", with: "another-command"),
            valid.replacingOccurrences(of: #""num_turns":0"#, with: #""num_turns":1"#)
        ] {
            XCTAssertThrowsError(try AntigravityUsageProvider.quotaWindows(from: Data(invalid.utf8)))
        }
    }

    func testRefusesUnsignedClientsAndUnsupportedVersions() {
        XCTAssertFalse(AntigravityCLI.isGoogleCLI(URL(fileURLWithPath: "/usr/bin/true")))
        XCTAssertFalse(AntigravityCLI.supportsUsage("1.5.29"))
        XCTAssertFalse(AntigravityCLI.supportsUsage("unknown"))
        XCTAssertTrue(AntigravityCLI.supportsUsage("1.5.30\n"))
        XCTAssertTrue(AntigravityCLI.supportsUsage("1.6.0"))
    }

    func testRejectsAccountChangesAndNonPersonalSignIn() async throws {
        let data = report(#"{"id":"gemini-weekly","window":"weekly","remaining_fraction":1}"#)
        let switched = AntigravityFixture([
            .success(Data("Signed in as first@example.com (Google OAuth).".utf8)),
            .success(data),
            .success(Data("Signed in as second@example.com (Google OAuth).".utf8))
        ])
        let provider = AntigravityUsageProvider { try await switched.run($0) }
        let account = try makeAccount(kind: .antigravity)
        do {
            _ = try await provider.fetchUsage(for: account, credential: nil, now: Date())
            XCTFail("A quota must belong to the same account before and after reading it.")
        } catch {
            XCTAssertEqual(error as? AntigravityCLI.Failure, .accountChanged)
        }
        let calls = await switched.calls
        XCTAssertEqual(calls, [["login", "--status"], ["usage", "--json"], ["login", "--status"]])
        let business = AntigravityUsageProvider { arguments in
            XCTAssertEqual(arguments, ["login", "--status"])
            return Data("Signed in as test@example.com (Google Cloud).".utf8)
        }
        do {
            _ = try await business.fetchUsage(for: account, credential: nil, now: Date())
            XCTFail("Only personal Google OAuth sign-ins are supported.")
        } catch {
            XCTAssertEqual(error as? AntigravityCLI.Failure, .missingIdentity)
        }
    }

    func testRefreshRetriesTheEntireIdentityCheckedReadOnTimeout() async throws {
        let account = try makeAccount(kind: .antigravity)
        let identity = Data("Signed in as test@example.com (Google OAuth).".utf8)
        let usage = report(#"{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75}"#)
        let commands = [["login", "--status"], ["usage", "--json"], ["login", "--status"]]
        let replies: [Result<Data, AntigravityCLI.Failure>] = [.success(identity), .success(usage), .success(identity)]
        for index in commands.indices {
            // Usage returned before a failed final identity check must be discarded.
            let partial: [Result<Data, AntigravityCLI.Failure>] = [.success(identity), .success(Data())]
            let fixture = AntigravityFixture(Array(partial.prefix(index)) + [.failure(.timedOut)] + replies)
            let provider = AntigravityUsageProvider { try await fixture.run($0) }
            let result = try await provider.fetchUsage(for: account, credential: nil, now: Date())
            XCTAssertEqual(result.snapshot.quotaWindows.value?.first?.usedPercent, 25)
            let calls = await fixture.calls
            XCTAssertEqual(calls, Array(commands.prefix(index + 1)) + commands)
        }
    }

    func testRefreshRetriesOnlyOneTimeoutAndNeverStartsSignIn() async throws {
        let account = try makeAccount(kind: .antigravity)
        for failure in [AntigravityCLI.Failure.timedOut, .signedOut, .commandFailed] {
            let attempts = failure == .timedOut ? 2 : 1
            let fixture = AntigravityFixture(Array(repeating: .failure(failure), count: attempts))
            let provider = AntigravityUsageProvider { try await fixture.run($0) }
            do {
                _ = try await provider.fetchUsage(for: account, credential: nil, now: Date())
                XCTFail("A failed identity check must stop refresh.")
            } catch {
                XCTAssertEqual(error as? AntigravityCLI.Failure, failure)
            }
            let calls = await fixture.calls
            XCTAssertEqual(calls, Array(repeating: ["login", "--status"], count: attempts))
        }
    }

    func testExplicitSignInRunsOnceAndReportsSignInErrors() async throws {
        typealias Failure = AntigravityCLI.Failure
        let cases: [(Result<Data, Failure>, Failure?)] = [
            (.success(Data()), nil),
            (.failure(.timedOut), .signInTimedOut),
            (.failure(.commandFailed), .signInFailed)
        ]
        for (reply, expected) in cases {
            let fixture = AntigravityFixture([reply])
            do {
                try await AntigravityCLI.signIn { try await fixture.run($0) }
                XCTAssertNil(expected)
            } catch let failure as Failure {
                XCTAssertEqual(failure, expected)
            }
            let calls = await fixture.calls
            XCTAssertEqual(calls, [["login"]])
        }
    }

    func testOnlyStatusExitOneMeansSignedOut() async {
        let failure = URL(fileURLWithPath: "/usr/bin/false")
        for command in [["login", "--status"], ["usage", "--json"], ["--version"]] {
            do {
                _ = try await AntigravityCLI.run(failure, arguments: command, timeout: .seconds(5))
                XCTFail("Expected the command to fail.")
            } catch {
                let expected: AntigravityCLI.Failure = command == ["login", "--status"] ? .signedOut : .commandFailed
                XCTAssertEqual(error as? AntigravityCLI.Failure, expected)
            }
        }
    }

    func testProcessDisablesBackgroundCLIUpdates() async throws {
        let output = try await AntigravityCLI.run(
            URL(fileURLWithPath: "/usr/bin/printenv"),
            arguments: ["AGY_CLI_DISABLE_AUTO_UPDATE"], timeout: .seconds(5)
        )
        XCTAssertEqual(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines), "true")
    }

    func testProcessReturnsAfterParentExitWhenHelperInheritsOutputPipe() async throws {
        let output = try await AntigravityCLI.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "/bin/sleep 5 & printf done"], timeout: .seconds(2)
        )
        XCTAssertEqual(output, Data("done".utf8))
    }

    func testProcessBoundsOutputAndDrainsBeforeReturning() async throws {
        let head = URL(fileURLWithPath: "/usr/bin/head")
        let output = try await AntigravityCLI.run(head, arguments: ["-c", "90000", "/dev/zero"], timeout: .seconds(5))
        XCTAssertEqual(output.count, 90_000)
        do {
            _ = try await AntigravityCLI.run(head, arguments: ["-c", "300000", "/dev/zero"], timeout: .seconds(5))
            XCTFail("Oversized output must be rejected.")
        } catch {
            XCTAssertEqual(error as? AntigravityCLI.Failure, .outputTooLarge)
        }
    }

    func testTimeoutAndCancellationBoundAStalledProcess() async throws {
        let sleep = URL(fileURLWithPath: "/bin/sleep")
        do {
            _ = try await AntigravityCLI.run(sleep, arguments: ["10"], timeout: .milliseconds(50))
            XCTFail("Expected the command deadline to expire.")
        } catch {
            XCTAssertEqual(error as? AntigravityCLI.Failure, .timedOut)
        }
        let task = Task {
            try await AntigravityCLI.run(sleep, arguments: ["10"], timeout: .seconds(15))
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    private func report(_ buckets: String) -> Data {
        Data("""
        {"status":"SUCCESS","num_turns":0,
         "command":{"name":"usage","data":{"groups":[{"buckets":[\(buckets)]}]}}}
        """.utf8)
    }
}

private actor AntigravityFixture {
    private let replies: [Result<Data, AntigravityCLI.Failure>]
    private(set) var calls: [[String]] = []

    init(_ replies: [Result<Data, AntigravityCLI.Failure>]) { self.replies = replies }

    func run(_ arguments: [String]) throws -> Data {
        let index = calls.count
        calls.append(arguments)
        guard replies.indices.contains(index) else { throw ProviderError.unsupportedAccount }
        return try replies[index].get()
    }
}
