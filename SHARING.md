# Sharing MeetingRecorder with someone else

There are two ways to share it. **The `.dmg` is by far the easiest for a teammate** —
it's a self-contained app with nothing to install. The `install.sh` (build-from-source)
flow is the alternative for developers who want to run/modify the code.

---

## Option A — Send a `.dmg` (recommended, Apple Silicon)

The `.dmg` bundles the transcription engine **and** `ffmpeg` inside the app, so your
teammate needs **no repo, no Homebrew, no `uv`, no toolchain** — just the `.dmg` and their
own OpenAI API key.

**You don't have to build anything** — point them at the
[latest release](https://github.com/SaharCarmel/MeetingRecorder/releases/latest)
and they download `MeetingRecorder-arm64.dmg` themselves.

**To cut your own `.dmg`** (an unreleased build, or a Developer ID–signed one):
```bash
cd MeetingRecorder
macos/MeetingRecorder/scripts/build-dmg.sh
# → macos/MeetingRecorder/MeetingRecorder-arm64.dmg  (~48 MB)
```
(Requires Homebrew `ffmpeg` + `dylibbundler` and `uv` on *your* build machine — the
teammate needs none of it.)

**Either way, they:**
1. Double-click the `.dmg`, drag **MeetingRecorder** into **Applications**.
2. **First launch only:** right-click the app → **Open** → **Open** (this clears macOS's
   quarantine; it's ad-hoc signed, not yet notarized). Or run once:
   `xattr -dr com.apple.quarantine /Applications/MeetingRecorder.app`
3. Click the menu-bar mic icon → **Settings**, paste their **OpenAI key**, and record.

Requirements on their Mac: **Apple Silicon**, **macOS 14+**. That's it.

> Want it to open with *zero* warnings (no right-click step)? That needs Apple
> **notarization** — see the bottom of this file. The build script already has the hook.

---

## Option B — Build from source (`install.sh`, for developers)

This path builds the app on their machine from the repo. It needs Command Line Tools
(`swift`), Homebrew, `ffmpeg`, `uv`, and this repo. Because the app is **built locally**,
macOS Gatekeeper doesn't block it.

## Requirements on the other Mac

- Apple Silicon Mac (the app builds for arm64).
- macOS 14 (Sonoma) or newer.
- [Homebrew](https://brew.sh) installed.
- Xcode **Command Line Tools** (the installer triggers this if missing — no full Xcode needed).
- An OpenAI API key — one key covers transcription, AI summaries, and auto titles.

## Step 1 — Get them the repo

Pick one:

- **Clone it (recommended):** the repo is public, so there is nothing to send.
  ```bash
  git clone https://github.com/SaharCarmel/MeetingRecorder.git
  cd MeetingRecorder
  ```
- **Zip:** if they'd rather not use git, compress the checkout and send it
  (AirDrop / Drive). They unzip it somewhere stable, e.g. `~/Projects/MeetingRecorder`.
  Build artifacts (`.build/`, `*.app`) are git-ignored, so a fresh clone is smaller.

## Step 2 — They run the installer

```bash
cd MeetingRecorder
./install.sh
```

The script:
1. Ensures Command Line Tools, `ffmpeg`, and `uv` are present (installs the last two via Homebrew).
2. Builds `MeetingRecorder.app` and copies it to `/Applications`.
3. Points the app at this repo as the engine, and launches it.

## Step 3 — They finish setup (once)

Click the menu-bar mic icon → **Settings**:
- Paste their **OpenAI API key** (required). It covers transcription plus AI summaries
  and real meeting titles.
- Transcriber dir is pre-filled; set Transcripts dir for a custom location.

Then: click **Start Recording**, allow the microphone prompt, and go. `⌥⌘R` toggles
recording globally; **Meetings…** browses transcripts and copies paths.

## Keeping it updated

When the app changes, re-run `./install.sh` (after `git pull`) to rebuild and reinstall.

---

## Notarization — removing the one-time right-click step

The `.dmg` is already **self-contained** (engine + `ffmpeg` bundled). The only thing
between it and a *zero-warning* double-click install is Apple **notarization**:

1. Enroll in the **Apple Developer Program** ($99/yr) → get a **Developer ID Application**
   certificate in your login Keychain.
2. Store notarytool credentials once: `xcrun notarytool store-credentials <profile-name>`.
3. Build with the hooks the script already has:
   ```bash
   MR_SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
   MR_NOTARY_PROFILE="<profile-name>" \
   macos/MeetingRecorder/scripts/build-dmg.sh
   ```
   This signs with the hardened runtime, notarizes, and staples the ticket — the result
   opens by double-click on any Mac with no warning.

Until then, the ad-hoc `.dmg` + one-time right-click → Open works fine.

## Also possible later

Universal build (Intel + Apple Silicon), auto-update, and bundling so users don't need
their own OpenAI key.
