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
        Text("Eligible coding agents share one monthly allowance, separate from Antigravity and Gemini Apps. Record the percentage remaining from any connected agent.")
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
    @State private var message: String?
    @State private var isSaving = false

    private var isAgent: Bool { account.kind == .googleAIUltraAgents }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if isAgent {
                    Section("Record Usage · \(account.displayName)") {
                        UltraAgentsHelp()
                    }
                    usageRow("Monthly allowance", value: $agentRemaining, reset: $agentReset)
                } else {
                    geminiFields
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            AccountSheetFooter(primaryTitle: "Save Reading", isSaving: isSaving, message: message, save: save)
        }
        .frame(width: 520, height: isAgent ? 395 : 600)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        message = nil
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

    @ViewBuilder
    private var geminiFields: some View {
        Section("Record Usage · \(account.displayName)") {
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
            Text("Check the Google account in your browser. Paste both rows in English or type the percentages used. Verify reset times in your Mac’s time zone. Blank fields stay unavailable.")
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
                .accessibilityLabel("\(title), \(isAgent ? "percent remaining" : "percent used")")
            Toggle("Include reset time", isOn: Binding(
                get: { reset.wrappedValue != nil },
                set: { reset.wrappedValue = $0 ? Date() : nil }
            ))
            .accessibilityLabel("\(title), include reset time")
            if let date = Binding(reset) {
                DatePicker("Resets", selection: date, displayedComponents: [.date, .hourAndMinute])
                    .accessibilityLabel("\(title), reset time")
            }
        }
    }
}
