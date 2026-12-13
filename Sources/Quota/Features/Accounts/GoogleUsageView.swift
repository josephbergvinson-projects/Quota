import QuotaCore
import SwiftUI

struct GoogleUsageLink: View {
    var body: some View {
        if let url = URL(string: "https://gemini.google.com/usage") {
            Link("Open Gemini Usage Limits", destination: url)
        }
    }
}

struct GoogleCreditsLink: View {
    var body: some View {
        if let url = URL(string: "https://one.google.com/ai/activity") {
            Link("Google AI credit activity", destination: url)
        }
    }
}

struct UltraAgentsLink: View {
    var body: some View {
        if let url = URL(string: "https://aistudio.google.com/docs/google-ai-plan-in-other-apps") {
            Link("Google AI Ultra pilot", destination: url)
        }
    }
}

struct UltraAgentsHelp: View {
    var body: some View {
        Text("Eligible coding agents share one monthly allowance separate from Antigravity and Gemini Apps. Use Record Usage to enter the percentage left shown by a connected agent.")
            .font(.callout)
        UltraAgentsLink()
    }
}

struct GoogleUsageView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let account: ConnectedAccount
    @State private var reading = GeminiAppsReading()
    @State private var agentRemaining = ""
    @State private var agentReset: Date?
    private var isAgent: Bool { account.kind == .googleAIUltraAgents }
    @State private var message: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if isAgent {
                    Section(account.displayName) {
                        UltraAgentsHelp()
                    }
                    usageRow("Monthly allowance", value: $agentRemaining, reset: $agentReset)
                } else {
                    geminiFields
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)
            if let message {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .padding(12)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button("Save Reading") {
                    isSaving = true
                    Task {
                        do {
                            let snapshot = try isAgent
                                ? GeminiAppsReading.agentSnapshot(
                                    accountID: account.id, remaining: agentRemaining, resetAt: agentReset, now: .now
                                )
                                : reading.snapshot(accountID: account.id, now: .now)
                            try await model.recordGoogleUsage(snapshot)
                            dismiss()
                        } catch {
                            message = error.localizedDescription
                            isSaving = false
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .disabled(isSaving)
            .padding(16)
        }
        .frame(width: 510, height: isAgent ? 395 : 575)
        .interactiveDismissDisabled(isSaving)
    }

    @ViewBuilder
    private var geminiFields: some View {
        Section("Record Gemini usage · \(account.displayName)") {
            HStack {
                GoogleUsageLink()
                Spacer()
                PasteButton(payloadType: String.self) { values in
                    do {
                        try reading.importUsage(values.first ?? "", now: .now)
                        message = nil
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
            Text("Copy both rows from Gemini in English and paste, or type the percentages used. Check the reset times in your Mac’s time zone. Blank fields are unavailable for this reading.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        usageRow("Current usage · 5 hours", value: $reading.current, reset: $reading.currentReset)
        usageRow("Weekly limit", value: $reading.weekly, reset: $reading.weeklyReset)
        Section("Google AI credits") {
            TextField("Balance (optional)", text: $reading.credits)
            GoogleCreditsLink()
        }
    }

    private func usageRow(_ title: String, value: Binding<String>, reset: Binding<Date?>) -> some View {
        Section(title) {
            TextField(isAgent ? "Remaining (%)" : "Used (%)", text: value, prompt: Text("0–100"))
            Toggle("Include reset time", isOn: Binding(
                get: { reset.wrappedValue != nil },
                set: { reset.wrappedValue = $0 ? Date() : nil }
            ))
            if let date = Binding(reset) {
                DatePicker("Resets", selection: date, displayedComponents: [.date, .hourAndMinute])
            }
        }
    }
}
