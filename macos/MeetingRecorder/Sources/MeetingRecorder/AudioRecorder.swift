import AVFoundation
import Foundation

/// Records audio from a chosen input device to a mono 16 kHz AAC `.m4a` file.
///
/// Files are written to
/// `~/Library/Application Support/MeetingRecorder/recordings/<ISO8601>.m4a`.
///
/// Built on `AVCaptureSession` rather than `AVAudioRecorder`, for two reasons
/// that are really one reason: `AVAudioRecorder` can neither target a specific
/// input device nor tell you what level it is receiving. It silently takes the
/// system default and reports success even when that device hands it nothing —
/// which is how three meetings were recorded as an hour of digital silence
/// apiece. `AVCaptureSession` gives us both the device choice and a live level
/// to prove capture is actually working.
final class AudioRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {

    /// What `startRecording` managed to set up. The caller needs the caveats,
    /// not just the URL — a recording from the wrong microphone, or from one
    /// another process has hogged, still "starts successfully".
    struct StartResult {
        let url: URL
        let deviceName: String
        /// The chosen device was gone, so the system default is being used.
        let didFallBack: Bool
        /// Another process holds this input exclusively; expect silence.
        let hogOwner: String?
    }

    private var session: AVCaptureSession?
    private var fileOutput: AVCaptureAudioFileOutput?
    private var currentURL: URL?
    private var stopContinuation: CheckedContinuation<URL?, Never>?

    /// Whether audio is being written to a file right now.
    private(set) var isRecording = false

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

    // MARK: - Level

    /// Current input level in dBFS (0 = full scale), or `nil` when no session is
    /// running. Values at the floor (around -120 and below) mean literal
    /// digital silence.
    ///
    /// Read from the live capture connection, so this reflects what is actually
    /// arriving from the device — not merely that a recorder object exists.
    var currentLevel: Float? {
        guard let channel = fileOutput?.connection(with: .audio)?.audioChannels.first else {
            return nil
        }
        return channel.averagePowerLevel
    }

    // MARK: - Recording

    /// Starts recording to a new `.m4a` file from the requested device.
    ///
    /// - Parameter deviceUID: `AudioDevices.systemDefaultUID` for the system
    ///   default, or a specific `AVCaptureDevice.uniqueID`.
    @discardableResult
    func startRecording(deviceUID: String) throws -> StartResult {
        guard let resolution = AudioDevices.resolve(uid: deviceUID) else {
            throw Self.failure("No audio input device is available.")
        }
        let device = resolution.device

        // Ask the HAL directly whether somebody else owns this input. CoreAudio
        // will happily start a capture on a hogged device and then deliver
        // nothing, so this is the only chance to name the problem up front.
        let hogOwner = AudioDeviceInspector.hogModeOwner(deviceUID: device.uniqueID)
            .map { AudioDeviceInspector.processName(pid: $0) ?? "pid \($0)" }

        let url = try Self.makeRecordingURL()

        let session = AVCaptureSession()
        session.beginConfiguration()

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw Self.failure("Could not record from \(device.localizedName).")
        }
        session.addInput(input)

        let output = AVCaptureAudioFileOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw Self.failure("Could not configure audio output.")
        }
        session.addOutput(output)
        session.commitConfiguration()

        // Applied *after* the output joins the session: an unattached
        // `AVCaptureAudioFileOutput` has no connection to configure, so
        // settings assigned earlier are silently dropped and the device's
        // native format is used instead — which produced 48 kHz / 165 kbps
        // files, roughly seven times the size of what the app used to write.
        output.audioSettings = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000
        ]

        // `startRunning()` blocks for a couple of hundred milliseconds. That is
        // a one-off cost at the top of a meeting, and paying it here keeps the
        // "am I recording?" answer synchronous for the caller.
        session.startRunning()
        output.startRecording(to: url, outputFileType: .m4a, recordingDelegate: self)

        self.session = session
        self.fileOutput = output
        self.currentURL = url
        self.isRecording = true

        return StartResult(
            url: url,
            deviceName: device.localizedName,
            didFallBack: resolution.didFallBack,
            hogOwner: hogOwner
        )
    }

    /// Stops recording and returns the finished file URL, if any.
    ///
    /// Asynchronous by necessity: `AVCaptureAudioFileOutput` finalises the
    /// MPEG-4 container on a background queue, and the file is not playable
    /// until it calls back. Returning the URL any earlier would hand the
    /// transcription engine a truncated file.
    func stopRecording() async -> URL? {
        guard let output = fileOutput, isRecording else {
            let url = currentURL
            teardown()
            return url
        }
        isRecording = false
        return await withCheckedContinuation { continuation in
            stopContinuation = continuation
            output.stopRecording()
        }
    }

    // MARK: - Monitoring (no meeting)

    /// Runs a capture purely to read levels — used by the Settings meter so a
    /// microphone can be tested *before* a meeting rather than after it.
    ///
    /// `AVCaptureAudioFileOutput` only reports channel levels while it is
    /// recording, so this writes a throwaway file that `stopMonitoring` deletes.
    func startMonitoring(deviceUID: String) throws {
        guard !isRecording else { return }
        try startRecording(deviceUID: deviceUID)
    }

    /// Stops a monitoring capture and deletes its throwaway recording.
    func stopMonitoring() async {
        guard let url = await stopRecording() else { return }
        try? FileManager.default.removeItem(at: url)
        currentURL = nil
    }

    // MARK: - Helpers

    private func teardown() {
        session?.stopRunning()
        session = nil
        fileOutput = nil
        isRecording = false
    }

    private static func failure(_ message: String) -> NSError {
        NSError(
            domain: "AudioRecorder",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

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

    // MARK: - AVCaptureFileOutputRecordingDelegate

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        teardown()
        let continuation = stopContinuation
        stopContinuation = nil
        // Even on error the partial file is worth handing back: the engine's
        // own silence check is a better judge of whether it holds a meeting
        // than an AVFoundation status code is.
        continuation?.resume(returning: outputFileURL)
    }
}
