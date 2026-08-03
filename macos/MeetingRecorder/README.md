# MeetingRecorder

A lightweight macOS **menu-bar app** that records your meeting audio, then transcribes (and optionally summarizes) it by driving the [`meeting-transcriber`](../../) Python engine. It lives entirely in the menu bar — no Dock icon, no main window.

## What it does

1. Click the menu-bar icon (or press the global hotkey) to start recording.
2. Audio is captured as mono 16 kHz AAC `.m4a` into `~/Library/Application Support/MeetingRecorder/recordings/`.
3. Click again (or press the hotkey) to stop. The app hands the file to the `meeting-transcriber` engine.
4. When transcription finishes you get a system notification with a **Reveal in Finder** action pointing at the saved transcript folder.

The menu-bar glyph reflects state: `mic` (idle), `record.circle.fill` (recording), `waveform` (transcribing), `exclamationmark.triangle` (error).

## Requirements

- **macOS 14 (Sonoma) or later** — `Package.swift` declares `.macOS(.v14)` and the
  bundle sets `LSMinimumSystemVersion` to `14.0`.
- The **`meeting-transcriber` engine** checked out locally (the repo root containing `pyproject.toml`).
- **[`uv`](https://docs.astral.sh/uv/)** and **`ffmpeg`** installed and on `PATH` (Homebrew: `brew install uv ffmpeg`). The app augments `PATH` with `/opt/homebrew/bin`, `/usr/local/bin`, and `~/.local/bin`, so a standard Homebrew install is found automatically.
- An **OpenAI API key**. The same key covers transcription and the AI summary.

## Build & run

Built with **Swift Package Manager only** — no Xcode project required (Command Line Tools / Swift 5.9+).

```bash
cd macos/MeetingRecorder

# Quick compile / sanity check
swift build

# Build the packaged, ad-hoc-signed MeetingRecorder.app bundle
./scripts/build-app.sh

# Launch it
open MeetingRecorder.app
```

The app is **non-sandboxed** and **ad-hoc signed** for local use only. It is non-sandboxed on purpose: it spawns the `uv` / `ffmpeg` subprocesses that do the actual transcription, which the App Sandbox would block. Because it is ad-hoc signed, macOS may prompt you to approve it on first launch (right-click → Open if Gatekeeper complains).

## First launch

- **Microphone permission:** the first time you start a recording, macOS asks for microphone access. You must **Allow** it — recording cannot start otherwise. You can later manage this in System Settings → Privacy & Security → Microphone.
- **Notifications:** the app requests notification permission so it can tell you when a transcript is ready.

## Settings

Open **Settings** from the menu-bar pull-down. Fields:

| Field | Purpose |
|-------|---------|
| **OpenAI API key** | Required, for transcription and the summary alike. Stored in the macOS Keychain. |
| **Transcriber directory** | Filesystem path to the `meeting-transcriber` repo root (the folder with `pyproject.toml`). A **Choose…** button opens a folder picker. |
| **Transcripts directory** | Where finished transcripts are written. Defaults to `~/MeetingTranscripts`. |
| **Language hint** | Optional language code (e.g. `en`, `he`). Leave blank for auto-detect. |
| **Enable summary** | Generate a GPT-5.6 Luna summary after transcription. |
| **Keep audio** | Retain the recorded `.m4a` after transcription. |

API keys are kept in the Keychain (service `com.saharcarmel.meetingrecorder`); the other preferences are stored in `UserDefaults`.

## Global hotkey

Press **⌥⌘R (Option+Command+R)** anywhere to toggle recording — the same as clicking Start/Stop in the menu. This is a system-wide Carbon hotkey and works even when the app is in the background.

## Under the hood

To transcribe, the app runs:

```
uv run --project <transcriberDir> meeting-transcriber transcribe <audio.m4a> --out <transcriptsDir>
```

adding `--language <hint>` when a language hint is set, and `--no-summary` when summaries are disabled. `OPENAI_API_KEY` is passed through the process environment. The saved transcript folder is parsed from the last non-empty line of the engine's stdout; a non-zero exit surfaces the stderr tail in an error notification.
