import Foundation
import XCTest
@testable import QuotaCore

final class GeminiAppsReadingTests: XCTestCase {
    func testAgentAllowanceIsRemainingAndHasNoInferredReset() throws {
        let account = try ConnectedAccount(displayName: "Agents", kind: .googleAIUltraAgents)
        XCTAssertEqual(account.kind.provider, .google)
        XCTAssertFalse(account.kind.canRefresh)
        XCTAssertFalse(account.kind.requiresCredential)
        let now = Date()
        let reading = try GeminiAppsReading.agentSnapshot(
            accountID: account.id, remaining: "23.5%", resetAt: nil, now: now
        )
        let window = try XCTUnwrap(reading.quotaWindows.value?.first)
        XCTAssertEqual(window.identifier, "google-ultra-agents-monthly")
        XCTAssertEqual(window.usedPercent, 76.5)
        XCTAssertNil(window.durationMinutes)
        XCTAssertNil(reading.resetAt.value)
        XCTAssertNil(reading.usageCredits?.value)
        XCTAssertEqual(UsageAnalytics.capacity(for: account, snapshot: reading, now: now).remainingFraction, 0.235)
        for value in ["", "101", "-3", "25% used"] {
            XCTAssertThrowsError(try GeminiAppsReading.agentSnapshot(
                accountID: account.id, remaining: value, resetAt: nil, now: now
            ))
        }
    }

    func testPastedUsageAndBillingReachDashboardAndPlannerWithoutAPIAccess() throws {
        let now = try Date("2026-12-13T17:00:00Z", strategy: .iso8601)
        let plan = try SubscriptionBillingDetails(planName: "Google AI Ultra", renewalDate: nil, costCADCents: nil)
        let account = try ConnectedAccount(displayName: "Gemini", kind: .geminiApps, subscriptionBilling: plan)
        XCTAssertEqual(account.kind.provider, .google)
        XCTAssertFalse(account.kind.canRefresh)
        XCTAssertFalse(account.kind.requiresCredential)
        XCTAssertFalse(account.kind.isManagedSubscription)
        XCTAssertEqual(try account.validated().subscriptionBilling, plan)
        XCTAssertNil(UsageProviderRegistry().provider(for: account))
        var reading = GeminiAppsReading()
        try reading.importUsage("""
            Current usage
            20% used Resets at 6:53 p.m.
            Weekly limit Resets Dec 17 at 1:53 p.m. 84% used
            Usage settings
            """, now: now, timeZone: .gmt)
        reading.credits = "0"
        let snapshot = try reading.snapshot(accountID: account.id, now: now)
        XCTAssertEqual(snapshot.source, .manual)
        XCTAssertEqual(snapshot.usageCredits?.value, .balance("0"))
        XCTAssertNil(snapshot.totalTokens.value)
        let capacity = UsageAnalytics.capacity(for: account, snapshot: snapshot, now: now)
        XCTAssertEqual(capacity.remainingFraction, 0.16)
        let interval = try XCTUnwrap(UsageAnalytics.forwardResetInterval(startingAt: now, calendar: .current))
        let events = UsageAnalytics.resetEvents(accounts: [account], snapshots: [snapshot], in: interval)
        XCTAssertEqual(events.map(\.resetsAt), [
            try Date("2026-12-13T18:53:00Z", strategy: .iso8601),
            try Date("2026-12-17T13:53:00Z", strategy: .iso8601)
        ])
    }

    func testImportHandlesYearRolloverAndLeavesAmbiguousTimesBlank() throws {
        let now = try Date("2026-12-31T23:00:00Z", strategy: .iso8601)
        var reading = GeminiAppsReading()
        try reading.importUsage("""
            Current usage Resets at 12:15 AM 0% used
            Weekly limit 90% used Resets Jan 3 at 12:30 PM
            """, now: now, timeZone: .gmt)
        XCTAssertEqual(reading.currentReset, try Date("2027-01-01T00:15:00Z", strategy: .iso8601))
        XCTAssertEqual(reading.weeklyReset, try Date("2027-01-03T12:30:00Z", strategy: .iso8601))
        try reading.importUsage("""
            Current usage 0% used Resets at 12:15 AM Resets at 12:16 AM
            Weekly limit 90% used Resets Jan 3
            """, now: now, timeZone: .gmt)
        XCTAssertNil(reading.currentReset)
        XCTAssertNil(reading.weeklyReset)
    }

    func testRejectsInvalidInputAndPreservesDraftOnFailedImport() throws {
        let now = Date()
        var reading = GeminiAppsReading()
        for value in ["", "-1", "NaN", "⇥", "100.1%", "1000%"] {
            reading.current = value
            XCTAssertThrowsError(try reading.snapshot(accountID: UUID(), now: now))
        }
        reading.current = "4,5%"
        let snapshot = try reading.snapshot(accountID: UUID(), now: now)
        XCTAssertEqual(snapshot.quotaWindows.value?.map(\.usedPercent), [4.5])
        XCTAssertNil(snapshot.resetAt.value)
        XCTAssertThrowsError(try reading.importUsage("Current usage 3% used Weekly limit 4% left", now: now))
        XCTAssertEqual(reading.current, "4,5%")
        reading.currentReset = now
        XCTAssertThrowsError(try reading.snapshot(accountID: UUID(), now: now))
        reading.currentReset = nil
        reading.credits = "-2"
        XCTAssertThrowsError(try reading.snapshot(accountID: UUID(), now: now))
    }
}
