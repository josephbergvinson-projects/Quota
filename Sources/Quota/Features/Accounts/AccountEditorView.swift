import QuotaCore
import SwiftUI

struct AccountEditorView: View {
    enum Mode {
        case add
        case edit(ConnectedAccount)

        var title: String {
            switch self {
            case .add: "Add Account"
            case .edit: "Edit Account"
            }
        }

        var existingAccount: ConnectedAccount? {
            guard case let .edit(account) = self else { return nil }
            return account
        }
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    @State private var displayName: String
    @State private var accountKind: AccountKind
    @State private var organizationIdentifier: String
    @State private var credential: String = ""
    @State private var subscriptionPlan: String
    @State private var subscriptionCost: String
    @State private var hasRenewalDate: Bool
    @State private var renewalDate: Date
    @State private var validationMessage: String?
    @State private var isSaving = false

    init(mode: Mode) {
        self.mode = mode
        let existing = mode.existingAccount
        _displayName = State(initialValue: existing?.displayName ?? AccountKind.chatGPTPro.displayName)
        _accountKind = State(initialValue: existing?.kind ?? .chatGPTPro)
        _organizationIdentifier = State(initialValue: existing?.organizationIdentifier ?? "")
        let billing = existing?.subscriptionBilling
        _subscriptionPlan = State(initialValue: billing?.planName ?? "")
        _subscriptionCost = State(initialValue: billing?.costCADCents.map {
            String(format: "%lld.%02lld", $0 / 100, $0 % 100)
        } ?? "")
        _hasRenewalDate = State(initialValue: billing?.renewalDate != nil)
        _renewalDate = State(initialValue: billing?.renewalDate
            ?? SubscriptionBillingDetails.billingDate(onLocalDayOf: .now))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Account") {
                    if let existing = mode.existingAccount {
                        LabeledContent("Type", value: existing.kind.displayName)
                    } else {
                        Picker("Type", selection: $accountKind) {
                            ForEach(AccountKind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        .onChange(of: accountKind) { _, newValue in
                            validationMessage = nil
                            displayName = newValue.displayName
                            organizationIdentifier = ""
                            credential = ""
                            subscriptionPlan = ""
                            subscriptionCost = ""
                            hasRenewalDate = false
                            renewalDate = SubscriptionBillingDetails.billingDate(onLocalDayOf: .now)
                        }
                    }

                    TextField("Name", text: $displayName)

                    if accountKind == .openAIAPI {
                        TextField("Organization ID (optional)", text: $organizationIdentifier)
                    }
                }

                if accountKind.isSubscription {
                    Section("Subscription Billing") {
                        TextField(
                            "Plan on invoice (optional)",
                            text: $subscriptionPlan,
                            prompt: Text("e.g. \(accountKind.provider == .google ? "Google AI Ultra" : accountKind.shortName)")
                        )
                        TextField("Cost per billing cycle (CAD)", text: $subscriptionCost, prompt: Text("e.g. 129.99"))
                        Toggle("Record a renewal date", isOn: $hasRenewalDate)
                        if hasRenewalDate {
                            DatePicker("Renewal date", selection: $renewalDate, displayedComponents: .date)
                                .environment(\.calendar, SubscriptionBillingDetails.billingCalendar)
                                .environment(\.timeZone, .gmt)
                        }
                        Text("Optional. Copy your invoice details here. Quota keeps them on this Mac and leaves the renewal date as entered.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let url = billingURL {
                            Link("Open provider billing settings", destination: url)
                        }
                    }
                }

                if accountKind.requiresCredential {
                    Section("Connection") {
                        SecureField(
                            mode.existingAccount == nil ? "Admin API key" : "New Admin API key",
                            text: $credential,
                            prompt: mode.existingAccount == nil ? nil : Text("Leave blank to keep the current key")
                        )
                        .privacySensitive()

                        Label(credentialGuidance, systemImage: "key.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Label(
                            "The key is stored in macOS Keychain and is never written to Quota's data file.",
                            systemImage: "lock.shield"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } else if accountKind == .antigravity {
                    Section("Connection") {
                        Label("Quota uses the current personal Google account in Antigravity CLI.", systemImage: "person.badge.key")
                            .font(.callout)
                        Text(mode.existingAccount == nil
                            ? "Use Google’s Antigravity CLI 1.5.30 or later. If you need to sign in, run agy login in Terminal."
                            : "To sign in again, choose Reconnect Antigravity in the account toolbar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let url = URL(string: "https://antigravity.google/docs/getting-started/?tab=cli") {
                            Link("Set up Antigravity CLI", destination: url)
                        }
                    }
                } else if accountKind == .googleAIUltraAgents {
                    Section("Usage") {
                        UltraAgentsHelp()
                    }
                } else if accountKind == .geminiApps {
                    Section("Usage") {
                        Text("Choose Record Usage to paste or enter your Gemini Apps limits. Check the Google account on the usage page before saving.")
                            .font(.callout)
                        GoogleUsageLink()
                    }
                } else if accountKind.isManagedSubscription {
                    Section("Connection") {
                        Label(
                            accountKind.isChatGPTSubscription
                                ? "Codex keeps a separate profile for each ChatGPT account and stores credentials in macOS Keychain."
                                : "Claude Code keeps a separate local profile for each Claude account.",
                            systemImage: "person.badge.key"
                        )
                        .font(.callout)

                        Text(mode.existingAccount == nil
                            ? "Finish signing in through your browser. Quota shows the limits and activity your client reports."
                            : "Use the account toolbar to sign in again. Editing these details leaves your sign-in unchanged.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            AccountSheetFooter(
                primaryTitle: primaryButtonTitle, isSaving: isSaving, message: validationMessage, save: save
            )
        }
        .frame(width: 520, height: accountKind.requiresCredential ? 500 : 600)
        .navigationTitle(mode.title)
        .interactiveDismissDisabled(isSaving)
    }

    private var billingURL: URL? {
        switch accountKind.provider {
        case .google: URL(string: "https://one.google.com/settings")
        case .anthropic: URL(string: "https://claude.ai/settings/billing")
        case .openAI: URL(string: "https://chatgpt.com/#settings/Billing")
        }
    }

    private var credentialGuidance: String {
        switch accountKind {
        case .openAIAPI:
            "Use an OpenAI organization Admin API key. Normal project API keys cannot access organization usage."
        case .anthropicAPI:
            "Use an Anthropic Admin API key (sk-ant-admin…) for a Claude Console organization. Workspace keys cannot access organization usage reports."
        case .chatGPTPlus, .chatGPTPro, .chatGPTSubscription,
             .claudePro, .claudeMax, .claudeSubscription, .antigravity, .geminiApps, .googleAIUltraAgents:
            "Use a supported provider credential."
        }
    }

    private var primaryButtonTitle: String {
        guard mode.existingAccount == nil else { return "Save" }
        if accountKind.isChatGPTSubscription {
            return "Connect ChatGPT"
        }
        if accountKind.isClaudeSubscription {
            return "Connect Claude"
        }
        return accountKind == .antigravity ? "Connect Antigravity" : "Add Account"
    }

    private func save() {
        validationMessage = nil
        isSaving = true

        do {
            let existing = mode.existingAccount
            let billing: SubscriptionBillingDetails? = if accountKind.isSubscription {
                try SubscriptionBillingDetails(
                    planName: subscriptionPlan,
                    renewalDate: hasRenewalDate ? renewalDate : nil,
                    costCADCents: SubscriptionBillingDetails.parseCADCents(subscriptionCost)
                )
            } else {
                nil
            }
            let account = try ConnectedAccount(
                id: existing?.id ?? UUID(),
                displayName: displayName,
                kind: existing?.kind ?? accountKind,
                organizationIdentifier: accountKind == .openAIAPI ? organizationIdentifier : nil,
                createdAt: existing?.createdAt ?? Date(),
                subscriptionBilling: billing
            )

            let replacementCredential: ProviderCredential?
            if !account.kind.requiresCredential || credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if existing == nil, account.kind.requiresCredential {
                    throw CredentialStoreError.emptyCredential
                }
                replacementCredential = nil
            } else {
                replacementCredential = try ProviderCredential(secret: credential)
            }

            Task {
                let succeeded: Bool
                if existing == nil, account.kind == .antigravity {
                    do {
                        try await model.connectAntigravity(account)
                        succeeded = true
                    } catch {
                        validationMessage = error.localizedDescription
                        succeeded = false
                    }
                } else if existing == nil {
                    succeeded = await model.addAccount(
                        account,
                        credential: replacementCredential,
                        initialSnapshot: nil
                    )
                } else {
                    succeeded = await model.updateAccount(
                        account,
                        replacementCredential: replacementCredential
                    )
                }
                isSaving = false
                if succeeded {
                    dismiss()
                }
            }
        } catch {
            validationMessage = error.localizedDescription
            isSaving = false
        }
    }
}

/// Keep validation and actions visible even when extra fields make the form scroll.
struct AccountSheetFooter: View {
    @Environment(\.dismiss) private var dismiss
    let primaryTitle: String
    let isSaving: Bool
    let message: String?
    let save: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            Divider()
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button(primaryTitle, action: save)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(isSaving)
            .padding(16)
        }
    }
}
