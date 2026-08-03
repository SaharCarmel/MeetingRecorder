import Foundation

/// A snapshot of all recorder-related settings, passed to the transcription engine.
struct RecorderSettings {
    var openAIKey: String
    /// Filesystem path to the meeting-transcriber repo root (contains pyproject.toml).
    var transcriberDir: String
    /// Output directory for transcripts.
    var transcriptsDir: String
    /// Language hint for transcription. "" means auto-detect.
    var languageHint: String
    var summaryEnabled: Bool
    var keepAudio: Bool
}

/// Observable settings store. Secret API keys are persisted in the Keychain;
/// all other preferences are persisted in UserDefaults. Changes write through
/// automatically via `didSet`.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    // MARK: Keychain keys
    private static let openAIKeychainKey = "openai-api-key"
    /// Retained only so a key stored by an older build can be deleted on
    /// launch. Summarization moved to OpenAI, so this secret is now dead
    /// weight and should not linger in the user's Keychain.
    private static let legacyAnthropicKeychainKey = "anthropic-api-key"

    // MARK: UserDefaults keys
    private enum DefaultsKey {
        static let transcriberDir = "transcriberDir"
        static let transcriptsDir = "transcriptsDir"
        static let languageHint = "languageHint"
        static let summaryEnabled = "summaryEnabled"
        static let keepAudio = "keepAudio"
        static let inputDeviceUID = "inputDeviceUID"
    }

    private let defaults = UserDefaults.standard

    /// Guards against writing back to storage while loading initial values.
    private var isLoaded = false

    // MARK: Secret keys (Keychain)

    @Published var openAIKey: String {
        didSet {
            guard isLoaded else { return }
            KeychainStore.set(Self.openAIKeychainKey, openAIKey)
        }
    }

    // MARK: Preferences (UserDefaults)

    @Published var transcriberDir: String {
        didSet {
            guard isLoaded else { return }
            defaults.set(transcriberDir, forKey: DefaultsKey.transcriberDir)
        }
    }

    @Published var transcriptsDir: String {
        didSet {
            guard isLoaded else { return }
            defaults.set(transcriptsDir, forKey: DefaultsKey.transcriptsDir)
        }
    }

    @Published var languageHint: String {
        didSet {
            guard isLoaded else { return }
            defaults.set(languageHint, forKey: DefaultsKey.languageHint)
        }
    }

    @Published var summaryEnabled: Bool {
        didSet {
            guard isLoaded else { return }
            defaults.set(summaryEnabled, forKey: DefaultsKey.summaryEnabled)
        }
    }

    @Published var keepAudio: Bool {
        didSet {
            guard isLoaded else { return }
            defaults.set(keepAudio, forKey: DefaultsKey.keepAudio)
        }
    }

    /// Which microphone to record from, as an `AVCaptureDevice.uniqueID`.
    /// `AudioDevices.systemDefaultUID` (empty) means "follow the system
    /// default", which stays the out-of-the-box behaviour.
    ///
    /// Stored by UID rather than name or index: names collide and indices shift
    /// whenever a device is plugged in, so either would eventually point at a
    /// different microphone than the one the user picked.
    @Published var inputDeviceUID: String {
        didSet {
            guard isLoaded else { return }
            defaults.set(inputDeviceUID, forKey: DefaultsKey.inputDeviceUID)
        }
    }

    private init() {
        // Load secrets from Keychain.
        openAIKey = KeychainStore.get(Self.openAIKeychainKey) ?? ""

        // Nothing reads the Anthropic key any more; drop it rather than leave
        // an orphaned secret behind. No-op after the first launch.
        KeychainStore.delete(Self.legacyAnthropicKeychainKey)

        // Load preferences from UserDefaults, falling back to defaults.
        transcriberDir = defaults.string(forKey: DefaultsKey.transcriberDir)
            ?? Self.defaultTranscriberDir()
        transcriptsDir = defaults.string(forKey: DefaultsKey.transcriptsDir)
            ?? (NSHomeDirectory() + "/MeetingTranscripts")
        languageHint = defaults.string(forKey: DefaultsKey.languageHint) ?? ""
        summaryEnabled = defaults.object(forKey: DefaultsKey.summaryEnabled) as? Bool ?? true
        keepAudio = defaults.object(forKey: DefaultsKey.keepAudio) as? Bool ?? true
        inputDeviceUID = defaults.string(forKey: DefaultsKey.inputDeviceUID) ?? ""

        isLoaded = true
    }

    /// Best-effort default for the transcriber repo directory: two levels up
    /// from the running executable, or empty if it cannot be determined.
    private static func defaultTranscriberDir() -> String {
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "")
        let candidate = exe
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let path = candidate.path
        return path.isEmpty ? "" : path
    }

    /// Returns an immutable snapshot of the current settings.
    func snapshot() -> RecorderSettings {
        RecorderSettings(
            openAIKey: openAIKey,
            transcriberDir: transcriberDir,
            transcriptsDir: transcriptsDir,
            languageHint: languageHint,
            summaryEnabled: summaryEnabled,
            keepAudio: keepAudio
        )
    }
}
