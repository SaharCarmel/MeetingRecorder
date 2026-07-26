import Foundation
import AVFoundation

/// Records microphone audio to a mono 16kHz AAC `.m4a` file.
///
/// Files are written to
/// `~/Library/Application Support/MeetingRecorder/recordings/<ISO8601>.m4a`.
final class AudioRecorder: NSObject, AVAudioRecorderDelegate {

    private var recorder: AVAudioRecorder?
    private var currentURL: URL?

    /// Requests microphone access from the user.
    /// - Returns: `true` if access is granted.
    static func requestPermission() async -> Bool {
        // If already authorized, short-circuit.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        @unknown default:
            return await AVCaptureDevice.requestAccess(for: .audio)
        }
    }

    /// Starts recording to a new `.m4a` file.
    /// - Returns: The URL of the file being written.
    func startRecording() throws -> URL {
        let url = try Self.makeRecordingURL()

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        guard recorder.record() else {
            throw NSError(
                domain: "AudioRecorder",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to start recording."]
            )
        }

        self.recorder = recorder
        self.currentURL = url
        return url
    }

    /// Stops recording and returns the finished file URL, if any.
    func stopRecording() -> URL? {
        guard let recorder = recorder else { return nil }
        recorder.stop()
        let url = currentURL
        self.recorder = nil
        self.currentURL = nil
        return url
    }

    /// Whether a recording is currently in progress.
    var isRecording: Bool {
        recorder?.isRecording ?? false
    }

    // MARK: - Helpers

    /// Builds a unique recording URL under Application Support, creating
    /// the containing directory if needed.
    private static func makeRecordingURL() throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport
            .appendingPathComponent("MeetingRecorder", isDirectory: true)
            .appendingPathComponent("recordings", isDirectory: true)

        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        // Colons are unsafe in filenames; replace them.
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")

        // The stamp is only second-granular, so stopping and immediately
        // restarting inside the same second would reuse the path — and clobber a
        // file that is already queued for transcription. Claim a free name.
        var url = dir.appendingPathComponent("\(stamp).m4a", isDirectory: false)
        var suffix = 1
        while fm.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(stamp)-\(suffix).m4a", isDirectory: false)
            suffix += 1
        }
        return url
    }

    // MARK: - AVAudioRecorderDelegate

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        // No-op: the file URL is returned synchronously from stopRecording().
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        // Encoding errors are surfaced via the returned URL being absent/empty.
    }
}
