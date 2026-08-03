import SwiftUI
import AppKit

/// Settings window for MeetingRecorder.
///
/// Provides fields for the API key (stored in the Keychain), the transcriber repo
/// directory, the transcripts output directory, an optional language hint, and
/// toggles for summary generation and audio retention. Binds to the shared
/// ``SettingsStore`` provided via the environment.
struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var devices: AudioDevices

    var body: some View {
        Form {
            Section("API Key") {
                SecureField("OpenAI API Key", text: $settings.openAIKey)
                    .textContentType(.password)
            }

            Section("Microphone") {
                Picker("Input Device", selection: $settings.inputDeviceUID) {
                    Text("System Default").tag(AudioDevices.systemDefaultUID)
                    Divider()
                    ForEach(devices.devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                // Testing a microphone before a meeting is the whole point:
                // the alternative is discovering it was dead an hour later.
                MicrophoneTestMeter(deviceUID: settings.inputDeviceUID)
            }

            Section("Paths") {
                pathRow(
                    title: "Transcriber Directory",
                    text: $settings.transcriberDir,
                    chooseDirectory: true
                )
                pathRow(
                    title: "Transcripts Directory",
                    text: $settings.transcriptsDir,
                    chooseDirectory: true
                )
            }

            Section("Transcription") {
                TextField(
                    "Language Hint (blank = auto-detect)",
                    text: $settings.languageHint
                )
                Toggle("Generate summary", isOn: $settings.summaryEnabled)
                Toggle("Keep audio recordings", isOn: $settings.keepAudio)
            }

            Section("Shortcut") {
                LabeledContent("Toggle Recording") {
                    Text("Option + Command + R")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
    }

    /// A labeled text field with a trailing "Choose…" button that opens an
    /// `NSOpenPanel` to pick a folder (or file) and writes the chosen path back
    /// into the bound string.
    @ViewBuilder
    private func pathRow(
        title: String,
        text: Binding<String>,
        chooseDirectory: Bool
    ) -> some View {
        HStack {
            TextField(title, text: text)
            Button("Choose…") {
                choosePath(into: text, chooseDirectory: chooseDirectory)
            }
        }
    }

    /// Presents an `NSOpenPanel` and stores the selected path into `text`.
    private func choosePath(into text: Binding<String>, chooseDirectory: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = chooseDirectory
        panel.canChooseFiles = !chooseDirectory
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if !text.wrappedValue.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: text.wrappedValue)
        }
        if panel.runModal() == .OK, let url = panel.url {
            text.wrappedValue = url.path
        }
    }
}
