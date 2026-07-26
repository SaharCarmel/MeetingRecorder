# meeting-transcriber

Record your face-to-face meetings and get clean, **agent-accessible** transcripts —
one command, powered by OpenAI speech-to-text.

Built because a lot of real work happens in rooms, not in chat threads, and that
knowledge should be available to the agents you already work with.

---

## Install the macOS app (menu-bar recorder)

The easiest way to use this is the **MeetingRecorder** menu-bar app: click the mic icon
(or press <kbd>⌥⌘R</kbd>) to record, and the transcript + AI summary land automatically in
your transcripts folder. Browse them, read summaries, and copy paths from the
**Meetings…** window.

**Back-to-back meetings just work.** Stopping a recording hands it to a background job and
frees the app immediately, so you can start the next meeting a second later — transcription
of the previous one keeps running behind it. Any number transcribe in parallel; the menu
lists what's still in flight, notifies you as each finishes, and offers a **Retry** on any
that fail. If you quit while a transcription is running the app warns you, and resumes it
the next time you open it.

**Requirements:** Apple-Silicon Mac · macOS 14+ · [Homebrew](https://brew.sh) · an OpenAI
API key — one key covers transcription and summaries alike.

**Install — one command:**

```bash
./install.sh
```

It installs `ffmpeg` + `uv` via Homebrew, builds the app, copies it to `/Applications`,
and launches it. Then open **Settings** from the mic icon and paste your OpenAI key.
Because you build it locally, macOS Gatekeeper does **not** block it — no notarization
needed.

**Sharing it with a teammate?** Build a self-contained Apple-Silicon `.dmg` — engine +
`ffmpeg` bundled inside, nothing for them to install:

```bash
macos/MeetingRecorder/scripts/build-dmg.sh   # → MeetingRecorder-arm64.dmg (~56 MB)
```

They drag it to Applications and (first launch only) right-click → Open. See
**[SHARING.md](SHARING.md)** for both the `.dmg` and build-from-source paths.

The rest of this README covers the underlying **command-line engine** that the app drives.

---

## Why

- **Face-to-face is where decisions happen.** This turns a voice memo into text your
  agents can read.
- **Agent-first storage.** Every meeting is a folder of Markdown + JSON in a
  predictable, greppable layout (see below). No database, no lock-in.
- **Handles real recordings.** Long files are transparently compressed and split at
  natural silences to satisfy OpenAI's upload and duration limits.

## Requirements

- Python ≥ 3.10
- [`ffmpeg`](https://ffmpeg.org/) on your `PATH` (`brew install ffmpeg`)
- An OpenAI API key in `OPENAI_API_KEY` (used for both transcription and summaries)

## Install

```bash
uv sync           # or: pip install -e .
```

## Usage

```bash
export OPENAI_API_KEY=sk-...   # transcription + AI summary

# Transcribe a recording (title/date inferred from the file + today)
meeting-transcriber transcribe "~/Downloads/Ha'umanim Street 2.m4a"

# With explicit metadata and a language hint
meeting-transcriber transcribe meeting.m4a \
  --title "Q3 strategy sync" --date 2026-07-21 --language he

# Skip the AI summary and save the transcript only
meeting-transcriber transcribe meeting.m4a --no-summary
```

The command prints the output folder path on stdout (so it composes in scripts and
agent tool calls).

### AI summary (GPT-5.6 Luna)

Each transcript is summarized by **GPT-5.6 Luna** into a `summary.md` (summary, topics,
decisions, action items), and the metadata is enriched with the same fields. The summary
may also supply a better meeting title. It runs on the same `OPENAI_API_KEY` as
transcription — there is no second provider to sign up for and no second key to manage.

A ~2,500-word transcript is well under 5k input tokens, so a summary costs a fraction of
a cent (Luna is $1 / $6 per 1M tokens). The model returns its answer through OpenAI's
Structured Outputs with a strict JSON schema, so the fields are validated rather than
parsed out of prose. Pass `--no-summary` to skip the step; the transcript still saves.

## How it works

OpenAI's transcription endpoint has two hard limits this tool works around for you:

| Limit | Value | How we handle it |
|-------|-------|------------------|
| Upload size | 25 MB | Re-encode to mono 16 kHz MP3 (the rate the models use internally). |
| Duration per request (gpt-4o models) | 1400 s (~23 min) | Split into chunks cut at silence points, transcribe each, stitch. |

Pipeline: `compress → probe duration → split at silence → transcribe each chunk → merge → save`.

## Storage layout (the agent contract)

```
transcripts/
  index.json                          # manifest of every meeting — start here
  2026-07-21-haumanim-street-2/
    transcript.md                     # human + agent readable, YAML frontmatter
    transcript.txt                    # plain text
    summary.md                        # AI summary/topics/decisions (if key set)
    metadata.json                     # duration, model, language, summary, ...
```

An agent discovers meetings by reading `transcripts/index.json` (each entry carries a
one-line summary), then opens the `transcript.md` or `summary.md` for any entry.
Stable, documented, and easy to point a skill at.

Because meetings can be transcribed in parallel, several engine processes may write this
folder at once. Two guarantees keep that safe, and they hold for concurrent CLI runs too:
each meeting claims its folder atomically (a same-day, same-title clash becomes
`…-same-name-2` rather than silently overwriting), and `index.json` is rewritten under an
exclusive lock via an atomic replace — a reader never sees a partial manifest. The lock
lives in a hidden `.index.lock` file, which agents should ignore.

For now transcripts live in a local folder. The longer-term plan is a remote store
(so meetings are available across devices and to cloud agents); the local folder
stays as the offline default and the agent contract above is designed to migrate
cleanly to a database-backed index.

## Roadmap — from CLI to one-tap recorder

This repo starts as the transcription **engine**. The product goal is a dead-simple
local recorder:

1. **CLI engine:** audio file → agent-accessible transcript + GPT-5.6 Luna
   summary/metadata. ✅
2. **macOS menu-bar recorder** (Swift/SwiftUI in `macos/MeetingRecorder/`): click or
   <kbd>⌥⌘R</kbd> to record; on stop it runs this pipeline and files the transcript +
   summary; a **Meetings…** window browses them and copies paths. ✅ (Install above.)
3. **Standalone, notarized `.app`:** bundle the engine + a static `ffmpeg` and notarize
   with an Apple Developer ID so it installs by drag-and-drop on any Mac, no repo/toolchain.
4. **Diarization (optional):** speaker labels via `gpt-4o-transcribe-diarize` — requires
   ≤ 23-min chunks plus cross-chunk speaker-stitching (see note below).
5. **Remote store:** move the transcripts folder behind a synced/remote database while
   keeping the same agent contract; local folder remains the offline default.
6. **Agent integration:** a skill/MCP surface so agents can search and cite meetings.

### Note on diarization tradeoffs

Speaker labels are valuable for meetings, but `gpt-4o-transcribe-diarize` caps each
request at **1400 s (~23 min)** and speaker IDs are **not consistent across chunks**
(Speaker 1 in chunk A ≠ Speaker 1 in chunk B). So diarizing a long meeting needs a
stitching step to reconcile speakers. Cost per minute is comparable to
`gpt-4o-transcribe` (~$0.006/min) — the expense is engineering, not dollars. Left
off by default until the stitching is built.

See `CONTRIBUTING` guidance in the issues once the repo is public.

## License

MIT © 2026 Sahar Carmel
