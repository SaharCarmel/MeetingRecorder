# Security Policy

## Reporting a vulnerability

**Please do not open a public issue for a security problem.**

Report it privately through GitHub:
[**Report a vulnerability**](https://github.com/SaharCarmel/MeetingRecorder/security/advisories/new).
That opens a private advisory only you and the maintainer can see.

Include what you were doing, what happened, and how to reproduce it. If you
have a proof of concept, even a rough one, include that too.

Expect a first response within a week. This is a side project maintained by one
person, so please be patient — and please give a reasonable window to ship a fix
before disclosing publicly.

## Supported versions

There are no tagged releases yet. The `main` branch is what is supported; fixes
land there.

## What this project touches

Worth knowing when you assess impact:

- **Your OpenAI API key** is stored in the macOS Keychain as a generic password
  under the service `com.saharcarmel.meetingrecorder`. It is passed to the
  engine through the subprocess environment. It is never written to disk in
  plaintext.
- **Meeting audio is uploaded to OpenAI**, and transcript text is too when
  summaries are enabled. See
  [Where your audio goes](README.md#where-your-audio-goes). Nothing is sent
  anywhere else — there is no backend, no telemetry, no analytics.
- **Transcripts are stored unencrypted** in a folder you choose, protected by
  nothing beyond normal filesystem permissions. They are real conversations;
  treat that folder accordingly.
- **The app is not sandboxed**, because it spawns `uv` and `ffmpeg`
  subprocesses. It builds `PATH` from `/opt/homebrew/bin`, `/usr/local/bin` and
  `~/.local/bin`, so anything writable on that `PATH` can influence what runs.
- **Builds are ad-hoc signed, not notarized.** You are trusting the source you
  built from.

## Out of scope

- The fact that audio is sent to OpenAI. That is documented, intentional, and
  the whole design — not a vulnerability. If it does not suit your threat
  model, this is not the right tool.
- Anything requiring an attacker who already has local access to your unlocked
  Mac.
