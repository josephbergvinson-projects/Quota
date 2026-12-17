import QuotaCore
import SwiftUI

struct OverviewDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedRange: UsageHistoryRange = .sevenDays

    var body: some View {
        Group {
            if !model.isLoaded {
                ProgressView("Loading Quota…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.accounts.isEmpty {
                emptyState
            } else {
                dashboard
            }
        }
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await model.refreshAll() }
                } label: {
                    Label("Refresh All", systemImage: "arrow.clockwise")
                }
                .disabled(model.isRefreshing || !model.hasRefreshableAccounts)
                .help("Refresh all connected provider accounts")
            }
        }
    }

    private var dashboard: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if hasDailyTokenReporting {
                    summaryMetrics
                }
                if model.hasRefreshableAccounts {
                    recommendation
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Accounts")
                        .font(.title3.weight(.semibold))
                    LazyVGrid(
                        columns: [
                            GridItem(
                                .adaptive(minimum: 264),
                                spacing: 14,
                                alignment: .top
                            )
                        ],
                        alignment: .leading,
                        spacing: 14
                    ) {
                        ForEach(model.dashboardSummary.capacities, id: \.account.id) { capacity in
                            AccountCapacityCard(capacity: capacity)
                        }
                    }
                }

                if !tokenBreakdown.dailyPoints.isEmpty {
                    UsageHistoryChart(
                        points: tokenBreakdown.dailyPoints,
                        dateInterval: tokenBreakdown.interval,
                        costIsComplete: tokenBreakdown.accountsReportingDailyUsage > 0
                            && tokenBreakdown.accountsReportingCost
                                == tokenBreakdown.accountsReportingDailyUsage,
                        costQualification: tokenBreakdown.costContributingProviders.contains(
                            .anthropic
                        ) ? "Anthropic excludes Priority Tier" : nil
                    )
                }
            }
            .padding(24)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your AI capacity at a glance")
                    .font(.largeTitle.weight(.semibold))
                Text("Known limits are kept separate from metrics providers do not expose.")
                    .foregroundStyle(.secondary)
                Text("Recommendations use connected accounts refreshed in the last six hours.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            HStack(spacing: 10) {
                if hasDailyTokenReporting {
                    UsageHistoryRangePicker(selection: $selectedRange)
                }

                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var recommendation: some View {
        if let recommendation = model.recommendedAccount,
           let remaining = recommendation.remainingFraction {
            Button {
                model.selection = .account(recommendation.account.id)
            } label: {
                HStack(spacing: 14) {
                    ProviderIcon(provider: recommendation.account.kind.provider, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Best recent account to use next")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(recommendation.account.displayName)
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)
                                .help(recommendation.account.displayName)
                            Text("· \(QuotaFormat.percentage(remaining)) left")
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        if let windowName = recommendation.limitingWindowName {
                            Text("Based on the most constrained reported window: \(windowName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let capturedAt = recommendation.capturedAt {
                            Text("Reported \(capturedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background {
                VisualEffectBackground(material: .menu)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(recommendation.account.kind.provider.tintColor.opacity(0.35), lineWidth: 1)
            }
        } else if !model.identityWarnings.isEmpty,
                  model.dashboardSummary.accountsWithKnownCapacity > 0 {
            HStack(spacing: 12) {
                Image(systemName: "person.2.badge.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Account identities need attention")
                        .font(.headline)
                    Text("Refresh or reconnect the affected subscriptions before relying on account rotation advice.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        } else {
            HStack(spacing: 12) {
                Image(systemName: "gauge.with.dots.needle.0percent")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No recent capacity reading")
                        .font(.headline)
                    Text("Refresh a connected account to get a recommendation.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var summaryMetrics: some View {
        if hasTokenSplit {
            ViewThatFits(in: .horizontal) {
                metricGrid(columns: 4)
                    .frame(minWidth: 4 * 180 + 3 * 12)
                metricGrid(columns: 2)
            }
        } else {
            HStack(spacing: 12) {
                Label("Total tokens", systemImage: "text.word.spacing")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(totalTokenValue)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: 0)
                Text(totalTokenDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.quaternary, lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var totalTokenValue: String {
        tokenBreakdown.totalTokens.map(QuotaFormat.compactNumber) ?? "—"
    }

    private func metricGrid(columns: Int) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns),
            spacing: 12
        ) {
            MetricCard(
                title: "Total tokens",
                value: totalTokenValue,
                detail: totalTokenDetail,
                symbol: "text.word.spacing"
            )
            MetricCard(
                title: "Uncached input",
                value: tokenBreakdown.uncachedInputTokens.map(QuotaFormat.compactNumber) ?? "—",
                detail: uncachedTokenDetail,
                symbol: "square.dashed"
            )
            MetricCard(
                title: "Cached input",
                value: tokenBreakdown.cachedInputTokens.map(QuotaFormat.compactNumber) ?? "—",
                detail: splitTokenDetail,
                symbol: "bolt.horizontal.circle"
            )
            MetricCard(
                title: "Output tokens",
                value: tokenBreakdown.outputTokens.map(QuotaFormat.compactNumber) ?? "—",
                detail: splitTokenDetail,
                symbol: "arrow.up.circle"
            )
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No accounts yet", systemImage: "gauge.with.dots.needle.0percent")
        } description: {
            Text("Add an OpenAI, Anthropic, or Google account to start tracking capacity.")
        } actions: {
            Button("Add Account…") {
                model.isShowingAddAccount = true
            }
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tokenBreakdown: DashboardTokenBreakdown {
        model.tokenBreakdown(range: selectedRange)
    }

    private var totalTokenDetail: String {
        guard tokenBreakdown.accountsReportingDailyUsage > 0 else {
            return "Daily token history is unavailable from connected providers"
        }
        return "\(selectedRange.description) · \(reportingAccountCount(tokenBreakdown.accountsReportingDailyUsage))"
    }

    private var splitTokenDetail: String {
        guard tokenBreakdown.accountsReportingTokenSplit > 0 else {
            return "Unavailable for accounts without provider-reported token splits"
        }
        return "\(selectedRange.description) · \(reportingAccountCount(tokenBreakdown.accountsReportingTokenSplit))"
    }

    private var hasTokenSplit: Bool {
        tokenBreakdown.uncachedInputTokens != nil
            || tokenBreakdown.cachedInputTokens != nil
            || tokenBreakdown.outputTokens != nil
    }

    private var hasDailyTokenReporting: Bool {
        tokenBreakdown.accountsReportingDailyUsage > 0
    }

    private var uncachedTokenDetail: String {
        guard tokenBreakdown.accountsReportingTokenSplit > 0 else {
            return splitTokenDetail
        }
        return "\(reportingAccountCount(tokenBreakdown.accountsReportingTokenSplit)) · includes cache writes"
    }

    private func reportingAccountCount(_ count: Int) -> String {
        count == 1 ? "Reported by 1 account" : "Reported by \(count) accounts"
    }
}

private struct AccountCapacityCard: View {
    @EnvironmentObject private var model: AppModel
    @ScaledMetric(relativeTo: .body) private var minimumCardHeight: CGFloat = 176
    let capacity: AccountCapacity

    var body: some View {
        Button {
            model.selection = .account(capacity.account.id)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProviderIcon(provider: capacity.account.kind.provider, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(capacity.account.displayName)
                            .font(.headline)
                            .lineLimit(1)
                            .help(capacity.account.displayName)
                        Text(model.planName(for: capacity.account))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(model.planName(for: capacity.account))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }

                CapacityBar(
                    capacity: capacity,
                    refreshFailed: didRefreshFail,
                    thirdPartyRemaining: thirdPartyRemaining
                )

                VStack(alignment: .leading, spacing: 7) {
                    resetLabel
                    readingLabel
                    if let bankedResetCredits, bankedResetCredits.availableCount > 0 {
                        let description = bankedResetDescription(bankedResetCredits)
                        let hasExpired = bankedResetHasPassedExpiry(bankedResetCredits)
                        Label(description, systemImage: hasExpired
                            ? "clock.badge.exclamationmark" : "arrow.counterclockwise.circle")
                            .foregroundStyle(hasExpired ? Color.orange : Color.secondary)
                            .help(description)
                    }
                }
                .labelStyle(CardMetadataStyle())
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: minimumCardHeight, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(.quaternary, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var thirdPartyRemaining: Double? {
        guard capacity.account.kind == .antigravity, let snapshot = model.latestSnapshots[capacity.account.id] else {
            return nil
        }
        return UsageAnalytics.antigravityThirdPartyRemaining(in: snapshot, now: model.now)
    }

    @ViewBuilder
    private var resetLabel: some View {
        if let reset = capacity.nextResetAt {
            let prefix = capacity.account.kind == .antigravity ? "Gemini reset" : "Next reset"
            Label("\(prefix) \(reset.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
        } else if capacity.windowActivation == .startsOnFirstUse {
            Label(capacity.isStale || didRefreshFail
                ? "Reset clock had not started" : "Reset clock starts on first use", systemImage: "play.circle")
        } else {
            Label("Reset unavailable", systemImage: "clock.badge.questionmark")
        }
    }

    @ViewBuilder
    private var readingLabel: some View {
        let manual = !capacity.account.kind.canRefresh
        let age = capacity.capturedAt?.formatted(.relative(presentation: .named))
        if didRefreshFail {
            Label(age.map { "Refresh failed · last reading \($0)" } ?? "Refresh failed",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        } else if let age {
            let action = manual ? "Recorded" : "Updated"
            let icon = manual ? "pencil" : "checkmark.circle"
            Label(capacity.isStale ? "Stale · \(action.lowercased()) \(age)" : "\(action) \(age)",
                  systemImage: capacity.isStale ? "clock.badge.exclamationmark" : icon)
                .foregroundStyle(capacity.isStale ? Color.orange : Color.secondary)
        } else {
            Label(manual ? "Record usage in account details" : "Not refreshed yet",
                  systemImage: manual ? "pencil" : "clock")
        }
    }

    private var bankedResetCredits: BankedResetCredits? {
        model.latestSnapshots[capacity.account.id]?.bankedResetCredits.value
    }

    private var didRefreshFail: Bool {
        if case .failed = model.refreshStates[capacity.account.id] {
            return true
        }
        return false
    }

    private func reportedExpiryCredits(_ credits: BankedResetCredits) -> [BankedResetCredit] {
        (credits.credits ?? [])
            .filter {
                ($0.status == .available || $0.status == .unknown)
                    && $0.expiresAt != nil
            }
            .sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    private func bankedResetHasPassedExpiry(_ credits: BankedResetCredits) -> Bool {
        reportedExpiryCredits(credits).contains { ($0.expiresAt ?? .distantFuture) <= model.now }
    }

    private func bankedResetDescription(_ credits: BankedResetCredits) -> String {
        let countDescription = credits.availableCount == 1
            ? "1 banked reset"
            : "\(credits.availableCount) banked resets"
        let usesLastReportedLanguage = capacity.isStale
            || didRefreshFail
            || bankedResetHasPassedExpiry(credits)
        let availabilityDescription = usesLastReportedLanguage
            ? "Last reported: \(countDescription)"
            : countDescription

        guard
            let earliestCredit = reportedExpiryCredits(credits).first,
            let earliestExpiry = earliestCredit.expiresAt
        else {
            return availabilityDescription
        }

        let formattedExpiry = earliestExpiry.formatted(date: .abbreviated, time: .shortened)
        if earliestExpiry <= model.now {
            return "\(availabilityDescription) · reported expiry passed \(formattedExpiry)"
        }
        let expiryLabel = usesLastReportedLanguage || earliestCredit.status == .unknown
            ? "reported expiry"
            : "earliest expiry"
        return "\(availabilityDescription) · \(expiryLabel) \(formattedExpiry)"
    }
}

private struct CardMetadataStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.frame(width: 14)
            configuration.title
        }
    }
}
