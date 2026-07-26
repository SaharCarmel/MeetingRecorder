#!/usr/bin/env bash
# MeetingRecorder installer — builds the menu-bar app from source and installs it
# to /Applications. Building locally means macOS Gatekeeper won't block it (no
# notarization needed for a self-built app).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$REPO_ROOT/macos/MeetingRecorder"
BUNDLE_ID="com.saharcarmel.meetingrecorder"

echo "==> MeetingRecorder installer"
echo "    repo: $REPO_ROOT"
echo

# --- Prerequisites ----------------------------------------------------------

# 1. Xcode Command Line Tools (provides `swift`).
if ! xcode-select -p >/dev/null 2>&1; then
  echo "==> Installing Xcode Command Line Tools (a system dialog will appear)…"
  xcode-select --install || true
  echo
  echo "    Finish the Command Line Tools install, then re-run this script."
  exit 1
fi
if ! command -v swift >/dev/null 2>&1; then
  echo "!! 'swift' not found even though Command Line Tools are present."
  echo "   Try: sudo xcode-select --reset"
  exit 1
fi

# 2. Homebrew (used to install ffmpeg + uv).
if ! command -v brew >/dev/null 2>&1; then
  echo "!! Homebrew is required. Install it from https://brew.sh and re-run."
  exit 1
fi

# 3. Engine tools: ffmpeg (audio) and uv (runs the Python engine).
for pkg in ffmpeg uv; do
  if ! command -v "$pkg" >/dev/null 2>&1; then
    echo "==> Installing $pkg via Homebrew…"
    brew install "$pkg"
  else
    echo "==> $pkg already installed"
  fi
done

# --- Build ------------------------------------------------------------------

echo "==> Building MeetingRecorder.app"
cd "$APP_DIR"
./scripts/build-app.sh

# --- Install ----------------------------------------------------------------

echo "==> Installing to /Applications"
rm -rf "/Applications/MeetingRecorder.app"
cp -R "MeetingRecorder.app" "/Applications/MeetingRecorder.app"

# Pre-point the app at this repo as the transcription engine, so the cofounder
# doesn't have to find it manually. (API keys are still entered per-user in
# Settings — we never script someone else's secrets.)
defaults write "$BUNDLE_ID" transcriberDir "$REPO_ROOT" 2>/dev/null || true

echo "==> Launching"
open "/Applications/MeetingRecorder.app"

cat <<EOF

────────────────────────────────────────────────────────────
✅ Installed. Look for the microphone icon in your menu bar.

Finish setup (once):
  1. Click the mic icon → Settings.
  2. Paste your OpenAI API key. That one key covers both the transcript
     and the AI summary + title.
  3. "Transcriber dir" is already set to:
        $REPO_ROOT
     "Transcripts dir" defaults to ~/MeetingTranscripts (change if you like).
  4. Click "Start Recording" and allow the microphone prompt.

Use it:
  • Click the mic icon (or press ⌥⌘R) to start/stop recording.
  • Click "Meetings…" to browse transcripts, read summaries, and copy paths.
────────────────────────────────────────────────────────────
EOF
