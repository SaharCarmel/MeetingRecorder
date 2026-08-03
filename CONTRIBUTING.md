# Contributing to MeetingRecorder

Thanks for being here. Bug reports, fixes and features are all welcome.

## Before you start

For anything larger than a bug fix, **open an issue first** and say what you
want to build. This project has opinions — particularly about the storage
layout — and it is better to find out we disagree before you have written the
code than after.

Small, obvious fixes (typos, a broken path, a crash) need no ceremony. Just
send the PR.

## Setting up

You need an Apple Silicon Mac on macOS 14+, Homebrew, and Xcode Command Line
Tools.

```bash
git clone https://github.com/SaharCarmel/MeetingRecorder.git
cd MeetingRecorder

# Python engine
uv sync                      # installs runtime + dev deps (ruff, pytest)
export OPENAI_API_KEY=sk-...

# macOS app
cd macos/MeetingRecorder
swift build                  # compile check
./scripts/build-app.sh       # packaged .app
```

`install.sh` does the whole app flow end to end if you would rather not run the
steps by hand.

## Before you open a PR

```bash
uv run ruff check .          # lint (line length 100)
uv run ruff format --check .
uv run pytest                # if you added tests
swift build                  # if you touched Swift
```

There is no CI yet, so please actually run these. There is also no test suite
yet — if you are adding non-trivial engine logic, tests are very welcome and
`pytest` is already wired up.

## What makes a good PR

- **One thing per PR.** A bug fix and a refactor in the same diff is two PRs.
- **Explain the why in the commit message**, not just the what. The existing
  history is a decent guide to the tone: say what was broken, why the obvious
  fix was wrong, what you did instead.
- **Stage only the files you touched.** Do not `git add -A` — this repo sits
  next to build artifacts, virtualenvs and (for some people) real transcripts.
- **Never commit a recording or a transcript.** `transcripts/`, `*.m4a`,
  `*.mp3`, `*.wav` and `*.webm` are gitignored for a reason: they are real
  private conversations, and once pushed they live in git history and on
  GitHub's servers even if you delete them later. If you need a fixture,
  generate one with macOS `say`.
- **Never commit an API key.** Keys belong in the Keychain or the environment.

## Things that are especially useful

- **Notarizing the release `.dmg`.** The prebuilt download exists; it is ad-hoc
  signed, so a first launch still needs right-click → Open. Notarization removes
  that — the build script already has the hook.
- **Tests for the engine** — chunking at silence boundaries, the atomic folder
  claim, and the `index.json` locking are the parts most worth pinning down.
- **Local transcription** as an option, for people who cannot send audio to
  OpenAI.
- **Intel / universal builds.** Today everything assumes arm64.

## Areas with sharp edges

- **Concurrency around `transcripts/`.** Several engine processes can write it
  at once. The atomic folder claim and the `index.json` lock are what keep that
  safe — read `storage.py` before changing either.
- **Silent audio.** The transcription models hallucinate fluent text from
  digital silence, which is why silent recordings are refused by default. Do
  not "fix" that by removing the guard.
- **The app is non-sandboxed on purpose.** It spawns `uv` and `ffmpeg`; the App
  Sandbox blocks that.

## Code of Conduct

By participating you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

Contributions are accepted under the [MIT License](LICENSE), the same license
as the project.
