import AppKit
import QuotaCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Refresh") {
                Picker(
                    "Automatic refresh",
                    selection: Binding(
                        get: { model.automaticRefreshInterval },
                        set: { model.setAutomaticRefreshInterval($0) }
                    )
                ) {
                    ForEach(AutomaticRefreshInterval.allCases) { interval in
                        Text(interval.displayName).tag(interval)
                    }
                }

                Text("Connected accounts also refresh on launch. Use Record Usage for Gemini Apps, Google AI credits and the Ultra coding agent allowance.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Privacy & storage") {
                LabeledContent("Usage history", value: "Local JSON")
                LabeledContent("Organization API keys", value: "macOS Keychain")
                LabeledContent("ChatGPT and Claude sign-ins", value: "Separate local profiles")
                LabeledContent("Antigravity sign-in", value: "Current CLI account")
                LabeledContent("Telemetry", value: "None")

                Button("Show Data Folder in Finder") {
                    showDataFolder()
                }
                .disabled(model.dataDirectoryURL == nil)
            }

            Section("Account connections") {
                Label(
                    "ChatGPT Plus and Pro use Codex for limits and token activity.",
                    systemImage: ProviderKind.openAI.symbolName
                )
                Label(
                    "Claude Pro and Max use Claude Code for limits and reset times.",
                    systemImage: ProviderKind.anthropic.symbolName
                )
                Label(
                    "Antigravity tracks Gemini and Claude/GPT limits separately. To sign in again, choose Reconnect Antigravity in its account toolbar.",
                    systemImage: ProviderKind.google.symbolName
                )
                Label(
                    "API organizations report usage and costs. Remaining capacity and reset times may be unavailable.",
                    systemImage: "building.2"
                )
            }
            .font(.callout)
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 560)
        .navigationTitle("Quota Settings")
    }

    private func showDataFolder() {
        guard let directoryURL = model.dataDirectoryURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            NSWorkspace.shared.activateFileViewerSelecting([directoryURL])
        } catch {
            model.presentedError = PresentedError(
                title: "Could not open data folder",
                message: error.localizedDescription
            )
        }
    }
}
