# MeetingRecorder

[![Download](https://img.shields.io/github/v/release/SaharCarmel/MeetingRecorder?label=Download%20.dmg&color=success&logo=apple&logoColor=white)](https://github.com/SaharCarmel/MeetingRecorder/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/Platform-macOS%2014%2B-black?logo=apple&logoColor=white)](#requirements)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-lightgrey?logo=apple&logoColor=white)](#requirements)
[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](macos/MeetingRecorder/Package.swift)
[![Python 3.10+](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)](pyproject.toml)

Record your in-person meetings and get clean, **agent-readable** transcripts — a macOS menu-bar app on top of a Python engine.

Built because a lot of real work happens in rooms, not in chat threads, and that knowledge should be available to the agents you already work with.

## Table of contents

- [Where your audio goes](#where-your-audio-goes)
- [Why](#why)
- [Install](#install)
- [Requirements](#requirements)
- [Usage](#usage)
- [What you get](#what-you-get)
- [The CLI engine](#the-cli-engine)
- [How it works](#how-it-works)
- [What it costs](#what-it-costs)
- [Build from source](#build-from-source)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [Security](#security)
- [License](#license)

## Where your audio goes

**This tool is not local-first. Your recordings are uploaded to OpenAI.** Most
open-source meeting notetakers run transcription on-device; this one does not,
so read this section before you record anything sensitive.

Concretely:

- **Audio leaves your machine.** Each recording is compressed and sent to
  OpenAI's transcription API. Long meetings are split and uploaded as several
  chunks.
- **Transcript text leaves your machine too**, if summaries are on. The
  transcript is sent to OpenAI to produce `summary.md`. Pass `--no-summary`
  (or turn off **Enable summary** in the app) to skip that call.
- **Everything else stays local.** Transcripts, summaries and metadata are
  written to a folder you choose. There is no server here, no account, no
  telemetry, and no database. Nothing is sent anywhere except OpenAI.
- **Your API key stays in the macOS Keychain**, under the service
  `com.saharcarmel.meetingrecorder`. It is never written to disk in plaintext
  and never committed.
- **You are responsible for consent.** Recording a conversation without telling
  the other people in the room is illegal in many places. Tell them.

What OpenAI does with that data is governed by their API terms, not by this
project. At time of writing, OpenAI states that API data is not used to train
their models by default — verify that yourself against their current policy if
it matters to you.

If you need audio that never leaves the machine, use a local-Whisper tool such
as [Meetily](https://github.com/Zackriya-Solutions/meetily) or
[Hyprnote](https://github.com/fastrepl/hyprnote) instead. That is a real
tradeoff and this README is not going to pretend otherwise.

## Why

- **Face-to-face is where decisions happen.** This turns a voice memo into text
  your agents can read.
- **Agent-first storage.** Every meeting is a folder of Markdown + JSON in a
  predictable, greppable layout. No database, no lock-in, no API to learn.
- **It handles real recordings.** Long files are compressed and split at natural
  silences to satisfy OpenAI's upload and duration limits, then stitched back
  together.
- **Back-to-back meetings just work.** Stopping a recording hands it to a
  background job and frees the app immediately, so the next meeting can start a
  second later while the previous one is still transcribing.

## Install

### Download the app (no toolchain needed)

**[Download MeetingRecorder-arm64.dmg →](https://github.com/SaharCarmel/MeetingRecorder/releases/latest)**

Drag it to Applications and you are done — the Python engine and `ffmpeg` are
bundled inside the app, so there is no Homebrew, no `uv`, no Xcode and no clone.

**On first launch only**, right-click the app → **Open** → **Open**. The build is
ad-hoc signed rather than notarized, so Gatekeeper asks once; every later launch
is normal. Same thing from the command line:

```bash
xattr -dr com.apple.quarantine /Applications/MeetingRecorder.app
```

Then open **Settings** from the menu-bar mic icon and paste your OpenAI key.

### Or build from source

The installer does the whole thing:

```bash
git clone https://github.com/SaharCarmel/MeetingRecorder.git
cd MeetingRecorder
./install.sh
```

That installs `ffmpeg` and `uv` via Homebrew, builds the app, copies it to
`/Applications`, and launches it. Because you build it locally, Gatekeeper does
not block it at all.

To produce your own self-contained `.dmg` — the same artifact published on the
releases page:

```bash
macos/MeetingRecorder/scripts/build-dmg.sh   # → MeetingRecorder-arm64.dmg (~48 MB)
```

See [SHARING.md](SHARING.md) for both paths.

## Requirements

| | |
|---|---|
| **Mac** | Apple Silicon (arm64) |
| **macOS** | 14 (Sonoma) or later |
| **Tooling** | [Homebrew](https://brew.sh), Xcode Command Line Tools |
| **Runtime** | `ffmpeg` and [`uv`](https://docs.astral.sh/uv/) (installed for you by `install.sh`) |
| **Python** | 3.10+ (for the CLI engine on its own) |
| **Account** | An OpenAI API key — one key covers transcription and summaries |

## Usage

Click the menu-bar mic icon, or press <kbd>⌥</kbd><kbd>⌘</kbd><kbd>R</kbd>
anywhere, to start and stop recording. On stop, the app hands the audio to the
engine and notifies you when the transcript is ready.

The menu-bar glyph tells you the state: `mic` idle, `record.circle.fill`
recording, `waveform` transcribing, `exclamationmark.triangle` failed.

Any number of meetings transcribe in parallel. The menu lists what is still in
flight, notifies you as each finishes, and offers **Retry** on failures. Quit
while a transcription is running and the app warns you, then resumes it next
launch. **Meetings…** browses everything you have recorded and copies paths.

## What you get

Every meeting is a folder. This layout is the contract — it is what makes the
output agent-readable, and it will not change without a major version bump.

```
transcripts/
  index.json                          # manifest of every meeting — start here
  2026-07-21-weekly-standup/
    transcript.md                     # human + agent readable, YAML frontmatter
    transcript.txt                    # plain text
    summary.md                        # AI summary/topics/decisions (if key set)
    metadata.json                     # duration, model, language, summary, ...
```

An agent discovers meetings by reading `transcripts/index.json` — each entry
carries a one-line summary — then opens the `transcript.md` or `summary.md` for
whichever entry it wants. Point a skill at the folder and it works.

Because meetings can transcribe in parallel, several engine processes may write
this folder at once. Two guarantees make that safe, and they hold for concurrent
CLI runs too: each meeting claims its folder atomically, so a same-day
same-title clash becomes `…-same-name-2` rather than silently overwriting; and
`index.json` is rewritten under an exclusive lock via an atomic replace, so a
reader never sees a partial manifest. The lock lives in a hidden `.index.lock`
file, which agents should ignore.

## The CLI engine

The app is a front-end for a Python CLI you can drive on its own — useful for
transcribing existing audio, or from a script or agent tool call.

```bash
uv sync                          # or: pip install -e .
export OPENAI_API_KEY=sk-...

# Transcribe a recording (title/date inferred from the file + today)
meeting-transcriber transcribe "~/Downloads/Weekly Standup.m4a"

# With explicit metadata and a language hint
meeting-transcriber transcribe meeting.m4a \
  --title "Q3 strategy sync" --date 2026-07-21 --language he

# Transcript only, no AI summary
meeting-transcriber transcribe meeting.m4a --no-summary
```

`transcribe` accepts `--title`, `--date`, `--language` (ISO-639-1 hint, default
auto-detect), `--out` (default `./transcripts`), `--model` (default
`gpt-4o-transcribe`), `--no-summary`, and `--allow-silent`. There is also
`meeting-transcriber unindex <slug>`, which drops a meeting from `index.json`
and leaves the folder alone.

Silent recordings are refused by default: the transcription models hallucinate
confident text from digital silence, so an empty room would otherwise produce a
plausible fake meeting. `--allow-silent` overrides it and flags the transcript.

The command prints the output folder path on stdout, so it composes in scripts
and agent tool calls.

## How it works

```
compress → probe duration → split at silence → transcribe each chunk → merge → save
```

OpenAI's transcription endpoint has two hard limits the engine works around for
you:

| Limit | Value | How it's handled |
|-------|-------|------------------|
| Upload size | 25 MB | Re-encode to mono 16 kHz MP3 — the rate the models use internally |
| Duration per request | 1400 s (~23 min) | Split into chunks cut at silence points, transcribe each, stitch |

Transcription uses `gpt-4o-transcribe`. Summaries use **GPT-5.6 Luna**, which
returns `summary.md` (summary, topics, decisions, action items) and enriches
`metadata.json` with the same fields — it may also supply a better meeting
title than the filename. The response comes back through OpenAI's Structured
Outputs with a strict JSON schema, so fields are validated rather than parsed
out of prose.

The app is a menu-bar-only agent (`LSUIElement`), non-sandboxed on purpose: it
spawns the `uv` and `ffmpeg` subprocesses that do the actual work, which the App
Sandbox would block.

## What it costs

You pay OpenAI directly; there is nothing else to pay for.

A ~2,500-word transcript is well under 5k input tokens, so a summary costs a
fraction of a cent (Luna is $1 / $6 per 1M tokens). Transcription runs about
$0.006/min. A one-hour meeting therefore lands around $0.36 plus a rounding
error for the summary.

## Build from source

Built with Swift Package Manager — no Xcode project required.

```bash
cd macos/MeetingRecorder
swift build              # quick compile / sanity check
./scripts/build-app.sh   # packaged, ad-hoc-signed MeetingRecorder.app
open MeetingRecorder.app
```

See [the app's README](macos/MeetingRecorder/README.md) for the settings
reference, permissions, and what the app shells out to.

## Roadmap

1. ~~CLI engine: audio file → agent-readable transcript + summary~~ ✅
2. ~~macOS menu-bar recorder~~ ✅
3. ~~Prebuilt release so installing is a drag-and-drop with no repo and no
   toolchain~~ ✅ — **notarization** is the piece still missing, to drop the
   one-time right-click → Open.
4. **System audio capture** — record both sides of a call, not just the room.
5. **Diarization (optional):** speaker labels via `gpt-4o-transcribe-diarize`.
   Capped at 1400 s per request, and speaker IDs are *not* consistent across
   chunks (Speaker 1 in chunk A ≠ Speaker 1 in chunk B), so a long meeting needs
   a stitching step to reconcile them. Cost per minute is comparable to
   `gpt-4o-transcribe` — the expense is engineering, not dollars. Left off until
   the stitching exists.
6. **Agent integration:** a skill/MCP surface so agents can search and cite
   meetings directly.

## Contributing

Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) for how to
set up, what to work on, and what a good PR looks like. Bug reports and feature
ideas belong in [issues](https://github.com/SaharCarmel/MeetingRecorder/issues).

By participating you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## Security

Please do not report security issues in public issues. See
[SECURITY.md](SECURITY.md) for how to report them privately.

## License

[MIT](LICENSE) © 2026 Sahar Carmel
