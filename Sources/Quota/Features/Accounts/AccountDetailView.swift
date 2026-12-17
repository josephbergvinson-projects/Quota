import QuotaCore
import SwiftUI

struct AccountDetailView: View {
    @EnvironmentObject private var model: AppModel
    let account: ConnectedAccount
    @State private var isConfirmingRemoval = false
    @State private var isRecordingUsage = false
    @State private var isShowingModelSpecificLimits = false
    @State private var isShowingClaudeCodeFallback = false
    @State private var claudeAuthorizationCode = ""
    @State private var isSubmittingClaudeCode = false
    @State private var selectedHistoryRange: UsageHistoryRange = .sevenDays

    private var snapshot: UsageSnapshot? {
        model.latestSnapshots[account.id]
    }

    private var capacity: AccountCapacity {
        UsageAnalytics.capacity(for: account, snapshot: snapshot, now: model.now)
    }

    private var supportedQuotaWindows: [QuotaWindow] {
        guard let snapshot else { return [] }
        return UsageAnalytics.supportedQuotaWindows(
            for: snapshot,
            accountKind: account.kind
        ).filter { window in
            UsageAnalytics.effectiveActivation(for: window, in: snapshot) == .startsOnFirstUse
                || (window.resetsAt.map { $0 > model.now } ?? true)
        }
    }

    private var planQuotaWindows: [QuotaWindow] {
        supportedQuotaWindows.filter { !isClaudeModelSpecificWindow($0) }
    }

    private var modelSpecificQuotaWindows: [QuotaWindow] {
        supportedQuotaWindows.filter(isClaudeModelSpecificWindow)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                accountHeader
                refreshFeedback
                if account.kind.isSubscription {
                    subscriptionSection
                }
                capacitySection
                metricGrid
                if account.kind.provider != .google {
                    historySection
                    modelBreakdown
                }
            }
            .padding(24)
        }
        .navigationTitle(account.displayName)
        .toolbar {
            ToolbarItemGroup {
                if account.kind.reportsIdentity {
                    subscriptionToolbarContent
                } else if !account.kind.canRefresh {
                    Button { isRecordingUsage = true } label: {
                        Label("Record Usage…", systemImage: "pencil")
                    }
                } else {
                    refreshButton
                }

                Menu {
                    Button("Edit Account…") {
                        model.editingAccount = account
                    }
                    Divider()
                    Button("Remove Account…", role: .destructive) {
                        isConfirmingRemoval = true
                    }
                    .disabled(account.kind == .antigravity && isSigningIn)
                } label: {
                    Label("Account Actions", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isRecordingUsage) {
            GoogleUsageView(account: account)
                .environmentObject(model)
        }
        .confirmationDialog(
            "Remove \(account.displayName)?",
            isPresented: $isConfirmingRemoval
        ) {
            Button("Remove Account", role: .destructive) {
                Task { await model.removeAccount(account) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removalMessage)
        }
    }

    private var accountHeader: some View {
        HStack(spacing: 14) {
            ProviderIcon(provider: account.kind.provider, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(account.displayName)
                    .font(.largeTitle.weight(.semibold))
                Text(connectionSourceLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let email = model.providerIdentityDescription(for: account.id) {
                    let historical = account.kind == .antigravity
                        ? !model.isVerifiedAntigravityAccount(account.id)
                        : didRefreshFail || isSigningIn
                    Label(historical ? "Last verified · \(email)" : email,
                          systemImage: historical ? "clock" : "person.crop.circle.badge.checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            if model.refreshStates[account.id] == .refreshing {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var subscriptionSection: some View {
        let billing = account.subscriptionBilling
        let reportedPlan = model.reportedPlan(for: account.id)
        let plan = model.planName(for: account)
        let billingToday = SubscriptionBillingDetails.billingDate(onLocalDayOf: model.now)
        let renewalPassed = billing?.renewalDate.map { $0 < billingToday } ?? false

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Subscription").font(.headline)
                Spacer()
                Button("Edit Billing Details…") {
                    model.editingAccount = account
                }
            }
            billingRow("Plan") { Text(plan) }
            if let enteredPlan = billing?.planName, enteredPlan != plan {
                billingRow("Plan on invoice") { Text(enteredPlan) }
            }
            if let reportedPlan, reportedPlan != plan {
                billingRow("Provider-reported tier") { Text(reportedPlan) }
            }
            billingRow(renewalPassed ? "Last entered renewal" : "Billing renewal") {
                if let renewal = billing?.renewalDate {
                    Text(renewal, format: Date.FormatStyle(
                        date: .abbreviated,
                        time: .omitted,
                        calendar: SubscriptionBillingDetails.billingCalendar,
                        timeZone: .gmt
                    ))
                } else {
                    Text("Not entered").foregroundStyle(.secondary)
                }
            }
            billingRow("Cost per billing cycle") {
                if let cents = billing?.costCADCents {
                    let amount = Decimal(cents) / 100
                    Text("\(amount.formatted(.currency(code: "CAD").locale(Locale(identifier: "en_CA")))) CAD")
                } else {
                    Text("Not entered").foregroundStyle(.secondary)
                }
            }
            Text("Billing dates are entered manually. Usage limits reset separately.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(.quaternary, lineWidth: 1)
        }
    }

    private func billingRow(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            value().monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func notice(_ message: String, icon: String, color: Color, lastReading: Date? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                if let lastReading {
                    Text("Last successful refresh · \(lastReading.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var refreshFeedback: some View {
        if let warning = model.refreshWarnings[account.id], !isSigningIn {
            notice(warning, icon: "exclamationmark.triangle", color: .orange)
        }

        if let warning = model.identityWarnings[account.id], !isSigningIn {
            notice(warning, icon: "person.2.badge.exclamationmark", color: .orange)
        }

        if account.kind.reportsIdentity {
            switch model.connectionStates[account.id] ?? .idle {
            case .starting:
                Label("Starting secure \(managedProviderName) sign-in…", systemImage: "person.badge.key")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .waitingInBrowser:
                VStack(alignment: .leading, spacing: 10) {
                    Label(managedBrowserMessage, systemImage: "safari")
                        .font(.callout)
                        .foregroundStyle(.blue)
                    if account.kind.isClaudeSubscription {
                        DisclosureGroup(
                            "Browser finished, but Quota is still waiting?",
                            isExpanded: $isShowingClaudeCodeFallback
                        ) {
                            claudeCodeFallbackControls
                                .padding(.top, 8)
                        }
                        .font(.caption)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            case let .failed(message):
                notice(message, icon: "person.crop.circle.badge.exclamationmark", color: .red)
            case .idle, .connected:
                EmptyView()
            }
        }

        if case let .failed(message) = model.refreshStates[account.id], !isSigningIn {
            notice(message, icon: "exclamationmark.triangle", color: .orange, lastReading: snapshot?.capturedAt)
        }
    }

    private var capacitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Capacity")
                    .font(.headline)
                Spacer()
                if let capturedAt = capacity.capturedAt {
                    Text(snapshot?.source == .manual
                        ? "Recorded \(capturedAt.formatted(.relative(presentation: .named)))"
                        : "Updated \(capturedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !account.kind.canRefresh {
                HStack {
                    if account.kind == .googleAIUltraAgents {
                        UltraAgentsLink()
                    } else {
                        GoogleUsageLink()
                    }
                    Spacer()
                    Button("Record Usage…") { isRecordingUsage = true }
                }
            }
            if !supportedQuotaWindows.isEmpty {
                quotaWindowRows(planQuotaWindows)

                if !modelSpecificQuotaWindows.isEmpty {
                    if !planQuotaWindows.isEmpty {
                        Divider()
                    }
                    DisclosureGroup(isExpanded: $isShowingModelSpecificLimits) {
                        VStack(alignment: .leading, spacing: 12) {
                            quotaWindowRows(modelSpecificQuotaWindows)
                        }
                        .padding(.top, 10)
                    } label: {
                        HStack {
                            Text("Model-specific limits")
                                .font(.callout.weight(.semibold))
                            Text("\(modelSpecificQuotaWindows.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let allowance = snapshot?.allowance.value, snapshot?.source != .claudeCodeOAuth {
                    Divider()
                    AdditionalAllowanceRow(
                        allowance: allowance,
                        isStale: capacity.isStale || didRefreshFail,
                        title: "Additional allowance"
                    )
                }
            } else if !account.kind.canRefresh {
                Text(account.kind == .googleAIUltraAgents
                    ? "Record the monthly percentage remaining from a participating coding agent."
                    : "Record the current and weekly percentages from Gemini to see remaining capacity.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                CapacityBar(capacity: capacity, refreshFailed: didRefreshFail)

                if let allowance = snapshot?.allowance.value, snapshot?.source != .claudeCodeOAuth {
                    HStack {
                        Text("\(QuotaFormat.amount(allowance.used, unit: allowance.unit)) used")
                        Spacer()
                        Text("\(QuotaFormat.amount(allowance.limit, unit: allowance.unit)) limit")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    UnavailableValue(
                        title: "Remaining allowance unavailable",
                        detail: (account.kind.isClaudeSubscription
                            ? snapshot?.quotaWindows.unavailability?.detail
                            : snapshot?.allowance.unavailability?.detail)
                            ?? "Refresh this account. The provider may not report a remaining allowance."
                    )
                }
            }

            if account.kind == .geminiApps || account.kind == .antigravity {
                Divider()
                HStack {
                    GoogleCreditsLink()
                    Spacer()
                    if case let .balance(balance) = snapshot?.usageCredits?.value {
                        Text("Last recorded · \(balance) credits")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }

            if account.kind.isClaudeSubscription {
                Divider()
                claudeUsageCreditsSection
            }

            if account.kind.isChatGPTSubscription {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Label("Usage credits", systemImage: "creditcard")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Text(codexUsageCreditsLabel)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .help("Paid Codex usage credits are separate from banked resets and subscription charges.")
            }

            if let bankedResetCredits = snapshot?.bankedResetCredits.value {
                Divider()
                BankedResetCreditsView(
                    credits: bankedResetCredits,
                    now: model.now,
                    isFreshReading: !capacity.isStale && !didRefreshFail
                )
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(.quaternary, lineWidth: 1)
        }
    }

    private var claudeUsageCreditsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Usage credits", systemImage: "creditcard")
                .font(.callout.weight(.semibold))

            if snapshot?.source == .claudeCodeOAuth, let allowance = snapshot?.allowance.value {
                AdditionalAllowanceRow(
                    allowance: allowance,
                    isStale: capacity.isStale || didRefreshFail,
                    title: "Monthly spending cap"
                )
            } else if let detail = snapshot?.allowance.unavailability?.detail,
                      snapshot?.source == .claudeCodeOAuth {
                Text(capacity.isStale || didRefreshFail ? "Last reported: \(detail)" : detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Prepaid balance not reported. Check Claude Settings → Usage.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var codexUsageCreditsLabel: String {
        guard let credits = snapshot?.usageCredits?.value else { return "Not reported" }
        let label: String
        switch credits {
        case let .balance(balance): label = balance
        case .unlimited: label = "Unlimited"
        case .availableWithoutBalance: label = "Available · balance not reported"
        case .noneAvailable: label = "None available"
        }
        return capacity.isStale || didRefreshFail ? "Last reported: \(label)" : label
    }

    @ViewBuilder
    private func quotaWindowRows(_ windows: [QuotaWindow]) -> some View {
        ForEach(windows) { window in
            QuotaWindowRow(
                window: window,
                activation: snapshot.map {
                    UsageAnalytics.effectiveActivation(for: window, in: $0)
                } ?? window.activation,
                isStale: capacity.isStale || didRefreshFail
            )
            if window.id != windows.last?.id {
                Divider()
            }
        }
    }

    private func isClaudeModelSpecificWindow(_ window: QuotaWindow) -> Bool {
        guard account.kind.isClaudeSubscription else { return false }
        return window.identifier.hasPrefix("model_scoped:")
            || window.identifier == "seven_day_opus"
            || window.identifier == "seven_day_sonnet"
    }

    @ViewBuilder
    private var metricGrid: some View {
        if hasReportedMetrics {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 165), spacing: 12)],
                spacing: 12
            ) {
                if let totalTokens = snapshot?.totalTokens.value {
                    MetricCard(
                        title: "Reported tokens",
                        value: QuotaFormat.compactNumber(totalTokens),
                        detail: reportingPeriodDescription,
                        symbol: "text.word.spacing"
                    )
                }
                if let inputTokens = snapshot?.inputTokens.value {
                    MetricCard(
                        title: "Input tokens",
                        value: QuotaFormat.compactNumber(inputTokens),
                        detail: reportingPeriodDescription,
                        symbol: "arrow.down.forward"
                    )
                }
                if let outputTokens = snapshot?.outputTokens.value {
                    MetricCard(
                        title: "Output tokens",
                        value: QuotaFormat.compactNumber(outputTokens),
                        detail: reportingPeriodDescription,
                        symbol: "arrow.up.forward"
                    )
                }
                if let requests = snapshot?.requests.value {
                    MetricCard(
                        title: "Requests",
                        value: QuotaFormat.compactNumber(requests),
                        detail: reportingPeriodDescription,
                        symbol: "arrow.left.arrow.right"
                    )
                }
                if let costUSD = snapshot?.costUSD.value {
                    MetricCard(
                        title: "Reported cost",
                        value: costUSD.formatted(
                            .currency(code: "USD").precision(.fractionLength(0...2))
                        ),
                        detail: account.kind == .anthropicAPI
                            ? "\(reportingPeriodDescription) · excludes Priority Tier"
                            : reportingPeriodDescription,
                        symbol: "dollarsign.circle"
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        let selectedBreakdown = accountHistoryBreakdown(for: selectedHistoryRange)
        if !selectedBreakdown.dailyPoints.isEmpty
            || (selectedHistoryRange != .all && !accountHistoryBreakdown(for: .all).dailyPoints.isEmpty) {
            UsageHistoryChart(
                points: selectedBreakdown.dailyPoints,
                dateInterval: selectedBreakdown.interval,
                tint: account.kind.provider.tintColor,
                rangeSelection: $selectedHistoryRange,
                costIsComplete: selectedBreakdown.accountsReportingDailyUsage > 0
                    && selectedBreakdown.accountsReportingCost
                        == selectedBreakdown.accountsReportingDailyUsage,
                costQualification: account.kind == .anthropicAPI
                    ? "excludes Priority Tier"
                    : nil
            )
        } else if !account.kind.isClaudeSubscription {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Usage over time")
                        .font(.headline)
                    Text("Provider-reported daily total tokens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ContentUnavailableView(
                    "No token history reported for this account",
                    systemImage: "chart.xyaxis.line"
                )
                .frame(height: 180)
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.quaternary, lineWidth: 1)
            }
        }
    }

    private func accountHistoryBreakdown(
        for range: UsageHistoryRange
    ) -> DashboardTokenBreakdown {
        model.tokenBreakdown(for: account, range: range)
    }

    @ViewBuilder
    private var modelBreakdown: some View {
        if let models = snapshot?.modelUsage.value, !models.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Usage by model")
                    .font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    GridRow {
                        Text("Model")
                        Text("Input")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Cached")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Output")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                    Divider()
                        .gridCellColumns(4)

                    ForEach(models) { usage in
                        GridRow {
                            Text(usage.model)
                                .lineLimit(1)
                                .help(usage.model)
                            Text(QuotaFormat.compactNumber(usage.inputTokens))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(QuotaFormat.compactNumber(usage.cachedInputTokens))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(QuotaFormat.compactNumber(usage.outputTokens))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.quaternary, lineWidth: 1)
            }
        }
    }

    private var reportingPeriodDescription: String {
        guard let period = snapshot?.reportingPeriod else { return "Latest reading" }
        return "\(period.start.formatted(date: .abbreviated, time: .omitted))–\(period.end.formatted(date: .abbreviated, time: .omitted))"
    }

    private var hasReportedMetrics: Bool {
        snapshot?.totalTokens.value != nil
            || snapshot?.inputTokens.value != nil
            || snapshot?.outputTokens.value != nil
            || snapshot?.requests.value != nil
            || snapshot?.costUSD.value != nil
    }

    private var connectionSourceLabel: String {
        switch account.kind {
        case .chatGPTPlus, .chatGPTPro, .chatGPTSubscription:
            "\(account.kind.displayName) · Codex"
        case .claudePro, .claudeMax, .claudeSubscription:
            "\(account.kind.displayName) · Claude Code"
        case .antigravity:
            "Google · Antigravity CLI"
        case .geminiApps, .googleAIUltraAgents:
            "\(account.kind.displayName) · Manual readings"
        case .openAIAPI:
            "Official OpenAI Admin API"
        case .anthropicAPI:
            "Official Anthropic Admin API"
        }
    }

    private var removalMessage: String {
        switch account.kind {
        case .chatGPTPlus, .chatGPTPro, .chatGPTSubscription:
            "Quota first asks Codex to sign out and deletes this isolated profile. It removes local history only after that cleanup succeeds, and it does not cancel your ChatGPT subscription."
        case .claudePro, .claudeMax, .claudeSubscription:
            "Quota first signs this isolated Claude Code profile out and deletes it. It removes local history only after that cleanup succeeds, and it does not cancel your Claude subscription or affect other profiles."
        case .antigravity, .geminiApps, .googleAIUltraAgents:
            "This removes the account and its local readings from Quota. Your Google sign-in and subscription stay active."
        case .openAIAPI, .anthropicAPI:
            "Quota first deletes this account's Admin API key from macOS Keychain, then removes its local history. If cleanup fails, the account stays so you can try again."
        }
    }

    private var isSigningIn: Bool {
        model.connectionStates[account.id]?.isInProgress == true
    }

    private var refreshButton: some View {
        Button {
            Task { await model.refresh(accountID: account.id) }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .help("Refresh")
        .disabled(model.refreshStates[account.id] == .refreshing ||
                  (account.kind == .antigravity && model.isSigningInToAntigravity))
    }

    @ViewBuilder
    private var subscriptionToolbarContent: some View {
        if isSigningIn {
            Button {
                Task {
                    switch account.kind.provider {
                    case .openAI: await model.cancelChatGPTLogin(accountID: account.id)
                    case .anthropic: await model.cancelClaudeLogin(accountID: account.id)
                    case .google: model.cancelAntigravityLogin(accountID: account.id)
                    }
                }
            } label: {
                Label("Cancel Sign-in", systemImage: "xmark.circle")
            }
            .help("Cancel Sign-in")
        } else {
            let connected = snapshot != nil || model.connectionStates[account.id] == .connected
                || account.kind == .antigravity
            let title = connected ? "Reconnect \(managedProviderName)" : "Connect \(managedProviderName)"
            Button {
                Task {
                    switch account.kind.provider {
                    case .openAI: await model.connectChatGPT(accountID: account.id)
                    case .anthropic: await model.connectClaude(accountID: account.id)
                    case .google: await model.reconnectAntigravity(accountID: account.id)
                    }
                }
            } label: {
                Label(title, systemImage: "person.badge.key")
            }
            .help(title)
            .disabled(model.refreshStates[account.id] == .refreshing ||
                      (account.kind == .antigravity && !model.canReconnectAntigravity))

            if connected { refreshButton }
        }
    }

    private var managedProviderName: String {
        switch account.kind.provider {
        case .openAI: "ChatGPT"
        case .anthropic: "Claude"
        case .google: "Antigravity"
        }
    }

    private var managedBrowserMessage: String {
        switch account.kind.provider {
        case .openAI: "Finish signing in to ChatGPT in your browser."
        case .anthropic: "Finish signing in to Claude in your browser. Choose the account you want to track."
        case .google: "Sign in with the original Google account in your browser. Antigravity CLI shares this sign-in."
        }
    }

    private var didRefreshFail: Bool {
        if case .failed = model.refreshStates[account.id] {
            return true
        }
        return false
    }

    private var claudeCodeFallbackControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open Claude's code-based sign-in, then paste the complete code shown there. This stays in the current secure sign-in session.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Open Code-Based Sign-in") {
                    Task { await model.openClaudeCodeFallback(accountID: account.id) }
                }
                SecureField("Claude sign-in code", text: $claudeAuthorizationCode)
                    .textFieldStyle(.roundedBorder)
                    .privacySensitive()
                    .onSubmit { submitClaudeCodeFallback() }
                Button("Complete Sign-in") {
                    submitClaudeCodeFallback()
                }
                .disabled(
                    isSubmittingClaudeCode
                        || claudeAuthorizationCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
    }

    private func submitClaudeCodeFallback() {
        guard !isSubmittingClaudeCode else { return }
        isSubmittingClaudeCode = true
        let code = claudeAuthorizationCode
        claudeAuthorizationCode = ""
        Task {
            _ = await model.submitClaudeCodeFallback(accountID: account.id, code: code)
            isSubmittingClaudeCode = false
        }
    }
}

private struct AdditionalAllowanceRow: View {
    let allowance: Allowance
    let isStale: Bool
    let title: String

    private var status: CapacityStatus {
        isStale ? .stale : .freshStatus(forRemainingFraction: allowance.remainingFraction)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Spacer()
                Text(
                    isStale
                        ? "\(formatted(allowance.remaining)) last reported"
                        : "\(formatted(allowance.remaining)) left"
                )
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(status.color)
            }
            CapacityProgressIndicator(
                remainingFraction: allowance.remainingFraction,
                status: status
            )
            Text("\(formatted(allowance.used)) used of \(formatted(allowance.limit))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func formatted(_ value: Double) -> String {
        QuotaFormat.amount(value, unit: allowance.unit, currencyCode: allowance.currencyCode)
    }
}

private struct BankedResetCreditsView: View {
    let credits: BankedResetCredits
    let now: Date
    let isFreshReading: Bool

    private static let collapsedExpiryGroupLimit = 3

    private var displayedCredits: [BankedResetCredit] {
        let eligibleCredits = (credits.credits ?? []).filter {
            $0.status == .available || $0.status == .unknown
        }
        return Array(
            eligibleCredits
                .sorted { left, right in
                    switch (left.expiresAt, right.expiresAt) {
                    case let (leftDate?, rightDate?):
                        leftDate < rightDate
                    case (_?, nil):
                        true
                    case (nil, _?):
                        false
                    case (nil, nil):
                        false
                    }
                }
                .prefix(credits.availableCount)
        )
    }

    private var expiryGroups: [ExpiryGroup] {
        Dictionary(grouping: displayedCredits, by: \.expiresAt)
            .compactMap { date, groupedCredits in
                guard let date else { return nil }
                return ExpiryGroup(
                    date: date,
                    count: groupedCredits.count,
                    hasUncertainStatus: groupedCredits.contains { $0.status == .unknown }
                )
            }
            .sorted { $0.date < $1.date }
    }

    private var nonExpiringCount: Int {
        displayedCredits.filter { $0.expiresAt == nil }.count
    }

    private var hasUncertainNonExpiringCredit: Bool {
        displayedCredits.contains { $0.expiresAt == nil && $0.status == .unknown }
    }

    private var visibleExpiryGroups: [ExpiryGroup] {
        Array(expiryGroups.prefix(Self.collapsedExpiryGroupLimit))
    }

    private var hiddenExpiryGroups: [ExpiryGroup] {
        Array(expiryGroups.dropFirst(Self.collapsedExpiryGroupLimit))
    }

    private var missingDetailCount: Int {
        max(0, credits.availableCount - displayedCredits.count)
    }

    private var hasPassedReportedExpiry: Bool {
        expiryGroups.contains { $0.date <= now }
    }

    private var usesLastReportedLanguage: Bool {
        !isFreshReading || hasPassedReportedExpiry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Banked resets", systemImage: "arrow.counterclockwise.circle")
                    .font(.callout.weight(.medium))
                Spacer()
                Text(
                    usesLastReportedLanguage
                        ? "Last reported: \(credits.availableCount)"
                        : "\(credits.availableCount) available"
                )
                    .font(.callout.weight(.semibold))
            }

            if credits.availableCount == 0 {
                Text(
                    usesLastReportedLanguage
                        ? "No banked resets were reported in this reading."
                        : "No banked resets available."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visibleExpiryGroups) { group in
                    expiryRow(group)
                }

                if !hiddenExpiryGroups.isEmpty {
                    DisclosureGroup(
                        hiddenExpiryGroups.count == 1
                            ? "Show 1 more expiry time"
                            : "Show \(hiddenExpiryGroups.count) more expiry times"
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(hiddenExpiryGroups) { group in
                                expiryRow(group)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if nonExpiringCount > 0 {
                    Label(
                        nonExpiringDescription,
                        systemImage: "infinity"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if missingDetailCount > 0 {
                    Label(
                        missingDetailCount == 1
                            ? "Expiry details unavailable for 1 banked reset"
                            : "Expiry details unavailable for \(missingDetailCount) banked resets",
                        systemImage: "questionmark.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .help("Earned Codex rate-limit resets reported by OpenAI")
    }

    private var nonExpiringDescription: String {
        if usesLastReportedLanguage || hasUncertainNonExpiringCredit {
            return nonExpiringCount == 1
                ? "1 reset was reported as non-expiring"
                : "\(nonExpiringCount) resets were reported as non-expiring"
        }
        return nonExpiringCount == 1
            ? "1 banked reset does not expire"
            : "\(nonExpiringCount) banked resets do not expire"
    }

    private func expiryRow(_ group: ExpiryGroup) -> some View {
        let label = expiryLabel(for: group)
        let formattedDate = group.date.formatted(date: .abbreviated, time: .shortened)
        let isPast = group.date <= now

        return HStack(alignment: .firstTextBaseline) {
            Label(label, systemImage: isPast ? "clock.badge.exclamationmark" : "clock")
            Spacer(minLength: 12)
            Text(formattedDate)
                .multilineTextAlignment(.trailing)
        }
        .font(.caption)
        .foregroundStyle(isPast ? Color.orange : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(formattedDate)")
    }

    private func expiryLabel(for group: ExpiryGroup) -> String {
        if group.date <= now {
            return group.count == 1
                ? "1 reported expiry passed"
                : "\(group.count) reported expiries passed"
        }
        if usesLastReportedLanguage || group.hasUncertainStatus {
            return group.count == 1
                ? "1 reported expiry"
                : "\(group.count) reported expiries"
        }
        return group.count == 1
            ? "1 reset expires"
            : "\(group.count) resets expire"
    }

    private struct ExpiryGroup: Identifiable {
        let date: Date
        let count: Int
        let hasUncertainStatus: Bool

        var id: Date { date }
    }
}

private struct QuotaWindowRow: View {
    let window: QuotaWindow
    let activation: QuotaWindowActivation?
    let isStale: Bool

    private var capacityStatus: CapacityStatus {
        isStale ? .stale : .freshStatus(forRemainingPercent: window.remainingPercent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(window.name)
                    .font(.callout.weight(.medium))
                Spacer()
                Text(
                    isStale
                        ? "\(window.remainingPercent.formatted(.number.precision(.fractionLength(0...1))))% last reported"
                        : "\(window.remainingPercent.formatted(.number.precision(.fractionLength(0...1))))% left"
                )
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(capacityStatus.color)
            }
            CapacityProgressIndicator(
                remainingFraction: window.remainingPercent / 100,
                status: capacityStatus
            )
            HStack {
                Text("\(window.usedPercent.formatted(.number.precision(.fractionLength(0...1))))% used")
                Spacer()
                if activation == .startsOnFirstUse {
                    Label(
                        isStale ? "Not started at last reading" : "Starts on first use",
                        systemImage: "play.circle"
                    )
                } else if let reset = window.resetsAt {
                    Label(reset.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                } else {
                    Text("Reset unavailable")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .help(capacityStatus.label)
    }
}
