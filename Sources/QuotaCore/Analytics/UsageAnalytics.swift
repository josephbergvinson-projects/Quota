import Foundation

public enum CapacityStatus: String, Sendable {
    case healthy
    case watch
    case low
    case exhausted
    case stale
    case unavailable

    public static func freshStatus(forRemainingFraction remainingFraction: Double) -> CapacityStatus {
        if remainingFraction == 0 { return .exhausted }
        if remainingFraction < 0.2 { return .low }
        if remainingFraction < 0.5 { return .watch }
        return .healthy
    }

    public static func freshStatus(forRemainingPercent remainingPercent: Double) -> CapacityStatus {
        freshStatus(forRemainingFraction: remainingPercent / 100)
    }
}

public struct AccountCapacity: Sendable, Equatable {
    public let account: ConnectedAccount
    public let remainingFraction: Double?
    public let limitingWindowName: String?
    public let nextResetAt: Date?
    public let windowActivation: QuotaWindowActivation?
    public let capturedAt: Date?
    public let isStale: Bool

    public init(
        account: ConnectedAccount,
        remainingFraction: Double?,
        limitingWindowName: String?,
        nextResetAt: Date?,
        windowActivation: QuotaWindowActivation? = nil,
        capturedAt: Date?,
        isStale: Bool
    ) {
        self.account = account
        self.remainingFraction = remainingFraction
        self.limitingWindowName = limitingWindowName
        self.nextResetAt = nextResetAt
        self.windowActivation = windowActivation
        self.capturedAt = capturedAt
        self.isStale = isStale
    }

    public var status: CapacityStatus {
        guard let remainingFraction else { return .unavailable }
        if isStale { return .stale }
        return .freshStatus(forRemainingFraction: remainingFraction)
    }
}

public struct DashboardSummary: Sendable {
    public let capacities: [AccountCapacity]
    public let averageRemainingFraction: Double?
    public let recommendedAccount: AccountCapacity?
    public let totalTokens: Int?
    public let totalInputTokens: Int?
    public let totalOutputTokens: Int?
    public let totalRequests: Int?
    public let totalCostUSD: Double?

    public var accountsWithKnownCapacity: Int {
        capacities.count { $0.remainingFraction != nil && !$0.isStale }
    }
}

public struct ResetEvent: Identifiable, Sendable, Equatable {
    public let id: String
    public let account: ConnectedAccount
    public let windowName: String
    public let resetsAt: Date
    public let remainingFraction: Double
    public let capturedAt: Date
    public let source: UsageSource

    public init(
        account: ConnectedAccount,
        windowIdentifier: String,
        windowName: String,
        resetsAt: Date,
        remainingFraction: Double,
        capturedAt: Date,
        source: UsageSource
    ) {
        self.id = "\(account.id.uuidString)|\(windowIdentifier)|\(Int(resetsAt.timeIntervalSince1970))"
        self.account = account
        self.windowName = windowName
        self.resetsAt = resetsAt
        self.remainingFraction = min(1, max(0, remainingFraction))
        self.capturedAt = capturedAt
        self.source = source
    }
}

/// A provider-reported quota window that is fully available but has no scheduled reset yet.
/// ChatGPT starts these rolling windows on first use, so presenting a future date before then
/// would turn a moving provider placeholder into a false calendar promise.
public struct AvailableQuotaWindow: Identifiable, Sendable, Equatable {
    public let id: String
    public let account: ConnectedAccount
    public let windowName: String
    public let remainingFraction: Double
    public let capturedAt: Date
    public let source: UsageSource

    public init(
        account: ConnectedAccount,
        windowIdentifier: String,
        windowName: String,
        remainingFraction: Double,
        capturedAt: Date,
        source: UsageSource
    ) {
        self.id = "\(account.id.uuidString)|\(windowIdentifier)|available"
        self.account = account
        self.windowName = windowName
        self.remainingFraction = min(1, max(0, remainingFraction))
        self.capturedAt = capturedAt
        self.source = source
    }
}

public enum UsageAnalytics {
    public static let capacityFreshnessInterval: TimeInterval = 6 * 60 * 60
    private static let uninitializedResetTolerance: TimeInterval = 5

    public static func dashboard(
        accounts: [ConnectedAccount],
        latestSnapshots: [UUID: UsageSnapshot],
        now: Date
    ) -> DashboardSummary {
        let capacities = accounts.map { account in
            capacity(for: account, snapshot: latestSnapshots[account.id], now: now)
        }

        let knownFractions = capacities
            .filter { !$0.isStale }
            .compactMap(\.remainingFraction)
        let averageRemaining = knownFractions.isEmpty
            ? nil
            : knownFractions.reduce(0, +) / Double(knownFractions.count)
        let recommended = capacities
            .filter { $0.remainingFraction != nil && !$0.isStale }
            .sorted { left, right in
                guard let leftRemaining = left.remainingFraction, let rightRemaining = right.remainingFraction else {
                    return left.remainingFraction != nil
                }
                if leftRemaining == rightRemaining {
                    return left.account.displayName.localizedStandardCompare(right.account.displayName) == .orderedAscending
                }
                return leftRemaining > rightRemaining
            }
            .first

        let snapshots = accounts.compactMap { latestSnapshots[$0.id] }
        return DashboardSummary(
            capacities: capacities,
            averageRemainingFraction: averageRemaining,
            recommendedAccount: recommended,
            totalTokens: sumAvailable(snapshots.map(\.totalTokens)),
            totalInputTokens: sumAvailable(snapshots.map(\.inputTokens)),
            totalOutputTokens: sumAvailable(snapshots.map(\.outputTokens)),
            totalRequests: sumAvailable(snapshots.map(\.requests)),
            totalCostUSD: sumAvailable(snapshots.map(\.costUSD))
        )
    }

    /// Antigravity's Claude/GPT pool can be exhausted while Gemini is still available.
    /// Only display a second figure when the CLI actually reported an active limit.
    public static func antigravityThirdPartyRemaining(in snapshot: UsageSnapshot, now: Date) -> Double? {
        guard snapshot.source == .antigravity else { return nil }
        return snapshot.quotaWindows.value?
            .filter { $0.identifier.hasPrefix("3p-") && ($0.resetsAt.map { $0 > now } ?? true) }
            .map { $0.remainingPercent / 100 }
            .min()
    }

    public static func capacity(
        for account: ConnectedAccount,
        snapshot: UsageSnapshot?,
        now: Date
    ) -> AccountCapacity {
        guard let snapshot else {
            return AccountCapacity(
                account: account,
                remainingFraction: nil,
                limitingWindowName: nil,
                nextResetAt: nil,
                capturedAt: nil,
                isStale: false
            )
        }

        let isStale = now.timeIntervalSince(snapshot.capturedAt) > capacityFreshnessInterval
            || snapshot.capturedAt.timeIntervalSince(now) > 5 * 60

        let supportedWindows = supportedQuotaWindows(
            for: snapshot,
            accountKind: account.kind
        )
        let capacityWindows: [QuotaWindow]
        if snapshot.source == .claudeCodeOAuth {
            // Model- and surface-specific Claude limits are useful planning context, but they
            // do not describe the account's general availability. Keep the dashboard and account
            // recommendation anchored to the two plan-wide limits shown by Claude Code.
            capacityWindows = supportedWindows.filter {
                $0.identifier == "five_hour" || $0.identifier == "seven_day"
            }
        } else if snapshot.source == .antigravity {
            // The optional third-party pool is independent of Gemini availability.
            capacityWindows = supportedWindows.filter { $0.identifier.hasPrefix("gemini-") }
        } else {
            capacityWindows = supportedWindows
        }
        let activeWindows = capacityWindows.filter { window in
            effectiveActivation(for: window, in: snapshot) == .startsOnFirstUse
                || (window.resetsAt.map { $0 > now } ?? true)
        }
        if let limitingWindow = activeWindows.min(by: { $0.remainingPercent < $1.remainingPercent }) {
            let activation = effectiveActivation(for: limitingWindow, in: snapshot)
            return AccountCapacity(
                account: account,
                remainingFraction: limitingWindow.remainingPercent / 100,
                limitingWindowName: limitingWindow.name,
                nextResetAt: activation == .startsOnFirstUse ? nil : limitingWindow.resetsAt,
                windowActivation: activation,
                capturedAt: snapshot.capturedAt,
                isStale: isStale
            )
        }

        if
            snapshot.source != .claudeCodeOAuth,
            let allowance = snapshot.allowance.value,
            snapshot.resetAt.value.map({ $0 > now }) ?? true
        {
            return AccountCapacity(
                account: account,
                remainingFraction: allowance.remainingFraction,
                limitingWindowName: "Current allowance",
                nextResetAt: snapshot.resetAt.value,
                capturedAt: snapshot.capturedAt,
                isStale: isStale
            )
        }

        return AccountCapacity(
            account: account,
            remainingFraction: nil,
            limitingWindowName: nil,
            nextResetAt: nil,
            capturedAt: snapshot.capturedAt,
            isStale: isStale
        )
    }

    /// Returns the quota windows that Quota supports for presentation. ChatGPT-backed Codex can
    /// expose model-specific and unrelated buckets. Quota retains the regular one-week window
    /// for Pro, plus the regular five-hour window for Plus, while filtering older saved readings
    /// through the same tier-aware policy. Manual readings remain untouched.
    public static func supportedQuotaWindows(
        for snapshot: UsageSnapshot,
        accountKind: AccountKind
    ) -> [QuotaWindow] {
        (snapshot.quotaWindows.value ?? []).filter {
            isSupportedWindow($0, source: snapshot.source, accountKind: accountKind)
        }
    }

    private static func isSupportedWindow(
        _ window: QuotaWindow,
        source: UsageSource,
        accountKind: AccountKind
    ) -> Bool {
        source != .chatGPTAppServer
            || ChatGPTQuotaWindowPolicy.isSupportedWindow(window, accountKind: accountKind)
    }

    /// Returns current windows whose reset clock has not started. These belong in today's
    /// planning context as immediately available capacity, not at a fabricated future time.
    public static func availableNowWindows(
        accounts: [ConnectedAccount],
        latestSnapshots: [UUID: UsageSnapshot]
    ) -> [AvailableQuotaWindow] {
        accounts.flatMap { account -> [AvailableQuotaWindow] in
            guard let snapshot = latestSnapshots[account.id] else { return [] }
            return supportedQuotaWindows(for: snapshot, accountKind: account.kind)
                .filter { effectiveActivation(for: $0, in: snapshot) == .startsOnFirstUse }
                .map { window in
                    AvailableQuotaWindow(
                        account: account,
                        windowIdentifier: window.identifier,
                        windowName: window.name,
                        remainingFraction: window.remainingPercent / 100,
                        capturedAt: snapshot.capturedAt,
                        source: snapshot.source
                    )
                }
        }
        .sorted { left, right in
            let accountOrder = left.account.displayName.localizedStandardCompare(
                right.account.displayName
            )
            if accountOrder == .orderedSame {
                return left.windowName.localizedStandardCompare(right.windowName) == .orderedAscending
            }
            return accountOrder == .orderedAscending
        }
    }

    public static func resetEvents(
        accounts: [ConnectedAccount],
        snapshots: [UsageSnapshot],
        in interval: DateInterval
    ) -> [ResetEvent] {
        let accountsByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        // An out-of-range reading can still move or remove a reset. Index all authoritative
        // readings by capture time, but avoid sorting and copying entire usage histories.
        let indicesByAccount = Dictionary(grouping: snapshots.indices) { snapshots[$0].accountID }
        let orderedIndices = indicesByAccount.mapValues { indices in
            indices.sorted { snapshots[$0].capturedAt < snapshots[$1].capturedAt }
        }
        let quotaReadingsByAccount = orderedIndices.mapValues { indices in
            indices.filter { snapshots[$0].source == .manual || snapshots[$0].quotaWindows.value != nil }
        }
        let allowanceReadingsByAccount = orderedIndices.mapValues { indices in
            indices.filter { snapshots[$0].allowance.value != nil }
        }
        var eventsByID: [String: ResetEvent] = [:]

        for snapshot in snapshots {
            guard let account = accountsByID[snapshot.accountID] else { continue }
            let rawQuotaWindows = snapshot.quotaWindows.value ?? []
            for window in rawQuotaWindows {
                guard let resetsAt = window.resetsAt, interval.containsHalfOpen(resetsAt) else { continue }
                guard !isClearlyUninitializedChatGPTWindow(window, in: snapshot) else { continue }
                guard isSupportedWindow(window, source: snapshot.source, accountKind: account.kind) else {
                    continue
                }
                if let newest = newestSnapshot(
                    before: resetsAt,
                    among: quotaReadingsByAccount[snapshot.accountID] ?? [],
                    in: snapshots
                ), newest.capturedAt > snapshot.capturedAt {
                    let revised = newest.quotaWindows.value?.first { $0.identifier == window.identifier }
                    if revised?.resetsAt != resetsAt { continue }
                }
                let event = ResetEvent(
                    account: account,
                    windowIdentifier: window.identifier,
                    windowName: window.name,
                    resetsAt: resetsAt,
                    remainingFraction: window.remainingPercent / 100,
                    capturedAt: snapshot.capturedAt,
                    source: snapshot.source
                )
                if let existing = eventsByID[event.id], existing.capturedAt >= event.capturedAt {
                    continue
                }
                eventsByID[event.id] = event
            }

            // A reading containing only an excluded provider bucket is not an
            // allowance reading. Keep the raw-window check so its reset cannot
            // reappear under the generic "Current allowance" label.
            if
                rawQuotaWindows.isEmpty,
                let allowance = snapshot.allowance.value,
                let resetsAt = snapshot.resetAt.value,
                interval.containsHalfOpen(resetsAt)
            {
                if let newest = newestSnapshot(
                    before: resetsAt,
                    among: allowanceReadingsByAccount[snapshot.accountID] ?? [],
                    in: snapshots
                ), newest.capturedAt > snapshot.capturedAt, newest.resetAt.value != resetsAt {
                    continue
                }
                let event = ResetEvent(
                    account: account,
                    windowIdentifier: "allowance",
                    windowName: "Current allowance",
                    resetsAt: resetsAt,
                    remainingFraction: allowance.remainingFraction,
                    capturedAt: snapshot.capturedAt,
                    source: snapshot.source
                )
                if let existing = eventsByID[event.id], existing.capturedAt >= event.capturedAt {
                    continue
                }
                eventsByID[event.id] = event
            }
        }

        return eventsByID.values.sorted {
            if $0.resetsAt == $1.resetsAt {
                return $0.account.displayName.localizedStandardCompare($1.account.displayName) == .orderedAscending
            }
            return $0.resetsAt < $1.resetsAt
        }
    }

    public static func forwardResetInterval(
        startingAt referenceDate: Date,
        calendar: Calendar
    ) -> DateInterval? {
        let anchorDay = calendar.startOfDay(for: referenceDate)
        guard let end = calendar.date(byAdding: .day, value: 8, to: anchorDay) else {
            return nil
        }
        return DateInterval(start: anchorDay, end: end)
    }

    private static func sumAvailable(_ metrics: [Metric<Int>]) -> Int? {
        let values = metrics.compactMap(\.value)
        guard !values.isEmpty else { return nil }
        var total = 0
        for value in values {
            guard value >= 0 else { return nil }
            let (updated, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = updated
        }
        return total
    }

    private static func sumAvailable(_ metrics: [Metric<Double>]) -> Double? {
        let values = metrics.compactMap(\.value)
        guard !values.isEmpty, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let total = values.reduce(0, +)
        return total.isFinite ? total : nil
    }

    /// Normalizes the explicit activation state and the exact sliding-placeholder signature from
    /// older saved Codex readings without treating the moving timestamp as a scheduled reset.
    public static func effectiveActivation(
        for window: QuotaWindow,
        in snapshot: UsageSnapshot
    ) -> QuotaWindowActivation? {
        if
            window.activation == .startsOnFirstUse,
            window.usedPercent == 0,
            window.resetsAt == nil,
            window.durationMinutes != nil
        {
            return .startsOnFirstUse
        }
        return isClearlyUninitializedChatGPTWindow(window, in: snapshot)
            ? .startsOnFirstUse
            : nil
    }

    private static func isClearlyUninitializedChatGPTWindow(
        _ window: QuotaWindow,
        in snapshot: UsageSnapshot
    ) -> Bool {
        guard
            snapshot.source == .chatGPTAppServer,
            window.usedPercent == 0,
            let durationMinutes = window.durationMinutes,
            let resetsAt = window.resetsAt
        else {
            return false
        }
        let expectedReset = snapshot.capturedAt.addingTimeInterval(Double(durationMinutes) * 60)
        return abs(resetsAt.timeIntervalSince(expectedReset)) <= uninitializedResetTolerance
    }

    private static func newestSnapshot(
        before date: Date,
        among orderedIndices: [Int],
        in snapshots: [UsageSnapshot]
    ) -> UsageSnapshot? {
        var lowerBound = 0
        var upperBound = orderedIndices.count
        while lowerBound < upperBound {
            let midpoint = lowerBound + (upperBound - lowerBound) / 2
            if snapshots[orderedIndices[midpoint]].capturedAt < date {
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint
            }
        }
        guard lowerBound > 0 else { return nil }
        return snapshots[orderedIndices[lowerBound - 1]]
    }
}

private extension DateInterval {
    func containsHalfOpen(_ date: Date) -> Bool {
        date >= start && date < end
    }
}
