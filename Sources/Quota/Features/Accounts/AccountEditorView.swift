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
                        .textFieldStyle(.roundedBorder)

                    if accountKind == .openAIAPI {
                        TextField("Organization ID (optional)", text: $organizationIdentifier)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                if accountKind.isSubscription {
                    Section("Subscription Billing") {
                        TextField("Plan on invoice (optional)", text: $subscriptionPlan,
                                  prompt: Text(accountKind.provider == .google ? "e.g. Google AI Ultra" : ""))
                        TextField("Cost per billing cycle (CAD)", text: $subscriptionCost, prompt: Text("e.g. 129.99"))
                        Toggle("Record a renewal date", isOn: $hasRenewalDate)
                        if hasRenewalDate {
                            DatePicker("Renewal date", selection: $renewalDate, displayedComponents: .date)
                                .environment(\.calendar, SubscriptionBillingDetails.billingCalendar)
                                .environment(\.timeZone, .gmt)
                        }
                        Text("Optional. Copy the details from your invoice or billing settings. Quota does not fetch billing data or advance this date automatically.")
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
                            mode.existingAccount == nil ? "Admin API key" : "New admin API key (leave blank to keep current)",
                            text: $credential
                        )
                        .textFieldStyle(.roundedBorder)

                        Label {
                            Text(credentialGuidance)
                        } icon: {
                            Image(systemName: "key.fill")
                        }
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
                        Label("Use the current Google sign-in in Antigravity CLI.", systemImage: "person.badge.key")
                        Text("Quota reads Gemini and Claude/GPT limits separately. Use Google’s Antigravity CLI 1.5.30 or later. If needed, run agy login in Terminal, then refresh.")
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
                        Text("Gemini Apps has its own limits. After adding the account, use Record Usage to paste or enter the readings from Google. Automatic refresh applies to Antigravity separately.")
                            .font(.callout)
                        GoogleUsageLink()
                    }
                } else if accountKind.isChatGPTSubscription {
                    Section("Connection") {
                        Label {
                            Text("Quota opens OpenAI's managed ChatGPT sign-in through the local Codex service. Codex keeps each account's tokens in macOS Keychain.")
                        } icon: {
                            Image(systemName: "person.badge.key")
                        }
                        .font(.callout)

                        Text("After adding the account, finish sign-in in your browser. Quota reads only the supported Codex quota windows and aggregate token history; other ChatGPT product limits stay unavailable.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if accountKind.isClaudeSubscription {
                    Section("Connection") {
                        Label {
                            Text("Quota asks Anthropic's installed Claude Code client to open its secure sign-in page. Claude Code keeps this account's managed session isolated in its own local profile.")
                        } icon: {
                            Image(systemName: "person.badge.key")
                        }
                        .font(.callout)

                        Text("After adding the account, finish sign-in in your browser. Quota reads only the usage windows and reset times Claude Code reports; token history and other missing metrics stay hidden.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let validationMessage {
                    Section {
                        Label(validationMessage, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            Divider()

            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSaving)
                Spacer()
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button(primaryButtonTitle) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            }
            .padding(16)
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
