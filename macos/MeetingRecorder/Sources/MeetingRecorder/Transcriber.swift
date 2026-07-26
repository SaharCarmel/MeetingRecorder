import Foundation

/// Spawns the Python `meeting-transcriber` engine via `uv` and returns the
/// saved transcript folder parsed from the process's stdout.
enum Transcriber {

    /// Error thrown when the transcription subprocess fails or produces no
    /// parseable output.
    struct TranscriptionError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs `uv run --project <transcriberDir> meeting-transcriber transcribe <audio> --out <transcriptsDir>`
    /// with an augmented environment, and returns the transcript folder URL
    /// parsed from the last non-empty line of stdout.
    ///
    /// - Parameters:
    ///   - audio: The finished `.m4a` recording to transcribe.
    ///   - settings: A snapshot of the current recorder settings.
    /// - Returns: The URL of the saved transcript folder.
    /// - Throws: ``TranscriptionError`` with a stderr tail on non-zero exit,
    ///   or when the folder path cannot be parsed from stdout.
    static func transcribe(audio: URL, settings: RecorderSettings) async throws -> URL {
        let home = NSHomeDirectory()

        // The engine subcommand + flags (shared by both invocation paths below).
        var engineArgs: [String] = [
            "transcribe", audio.path,
            "--out", settings.transcriptsDir,
        ]
        let hint = settings.languageHint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hint.isEmpty {
            engineArgs.append(contentsOf: ["--language", hint])
        }
        if !settings.summaryEnabled {
            engineArgs.append("--no-summary")
        }

        let process = Process()
        // Baseline PATH so `uv`/`ffmpeg` are discoverable (GUI apps don't
        // inherit the shell PATH).
        var pathValue = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:/usr/bin:/bin"

        // Prefer the bundled, self-contained engine shipped inside the .app
        // (Resources/engine/mt-engine + Resources/bin/{ffmpeg,ffprobe}). Fall
        // back to `uv run` against the source repo for local development.
        let bundledEngine = Bundle.main.resourceURL?.appendingPathComponent("engine/mt-engine")
        let bundledBin = Bundle.main.resourceURL?.appendingPathComponent("bin")
        if let engine = bundledEngine,
           FileManager.default.isExecutableFile(atPath: engine.path) {
            process.executableURL = engine
            process.arguments = engineArgs
            // Put the bundled ffmpeg/ffprobe first on PATH.
            if let bin = bundledBin {
                pathValue = bin.path + ":" + pathValue
            }
        } else {
            // The summary shares the engine's only dependency (`requests`), so
            // there is no optional extra to pull in here.
            var uvArgs = ["uv", "run", "--project", settings.transcriberDir]
            uvArgs.append("meeting-transcriber")
            uvArgs.append(contentsOf: engineArgs)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = uvArgs
        }

        // Augment the environment: PATH (above) plus the injected API key. One
        // key covers both transcription and the summary.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = pathValue
        environment["HOME"] = home
        environment["OPENAI_API_KEY"] = settings.openAIKey
        process.environment = environment

        // Capture stdout and stderr.
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Run the process off the calling actor/thread and await completion.
        // `.utility` rather than `.userInitiated`: several of these can run at
        // once behind a live recording, and the ffmpeg re-encode must not
        // compete with microphone capture for CPU.
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        throwing: TranscriptionError(
                            message: "Failed to launch uv: \(error.localizedDescription)"))
                    return
                }

                // Read both pipes fully before waiting to avoid deadlock on
                // large output.
                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let stdout = String(decoding: stdoutData, as: UTF8.self)
                let stderr = String(decoding: stderrData, as: UTF8.self)

                guard process.terminationStatus == 0 else {
                    let tail = Self.tail(of: stderr, lines: 20)
                    let detail = tail.isEmpty ? "no error output" : tail
                    continuation.resume(
                        throwing: TranscriptionError(
                            message:
                                "Transcription failed (exit \(process.terminationStatus)):\n\(detail)"
                        ))
                    return
                }

                // The engine prints the saved transcript folder as the last
                // non-empty line of stdout.
                guard let folderPath = Self.lastNonEmptyLine(of: stdout) else {
                    let tail = Self.tail(of: stderr, lines: 10)
                    let detail = tail.isEmpty ? "" : "\n\(tail)"
                    continuation.resume(
                        throwing: TranscriptionError(
                            message: "Could not parse transcript folder from output.\(detail)"))
                    return
                }

                continuation.resume(returning: URL(fileURLWithPath: folderPath))
            }
        }
    }

    // MARK: - Helpers

    /// Returns the last non-empty, trimmed line of `text`, or `nil` if none.
    private static func lastNonEmptyLine(of text: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// Returns the last `lines` non-empty lines of `text`, joined by newlines.
    private static func tail(of text: String, lines: Int) -> String {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return all.suffix(lines).joined(separator: "\n")
    }
}
