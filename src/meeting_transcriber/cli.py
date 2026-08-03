"""Command-line entry point.

Usage:
    meeting-transcriber transcribe AUDIO [--title T] [--date YYYY-MM-DD]
                                         [--model M] [--language he]
                                         [--out DIR]
    meeting-transcriber unindex SLUG [--out DIR]
"""

from __future__ import annotations

import argparse
import os
import sys
import tempfile
from datetime import date
from pathlib import Path

from . import summarize as summarize_mod
from .storage import save, unindex
from .transcribe import SilentAudioError, transcribe

#: Exit code for "the recording captured no audio". Distinct from the generic
#: usage/error codes so the caller can tell a dead microphone apart from a bad
#: API key — one is worth retrying, the other never is.
EXIT_SILENT_AUDIO = 3


def _cmd_transcribe(args: argparse.Namespace) -> int:
    api_key = os.environ.get("OPENAI_API_KEY")
    if not api_key:
        print("error: OPENAI_API_KEY is not set", file=sys.stderr)
        return 2

    audio = Path(args.audio).expanduser()
    if not audio.exists():
        print(f"error: file not found: {audio}", file=sys.stderr)
        return 2

    title = args.title or audio.stem
    meeting_date = args.date or date.today().isoformat()
    transcripts_dir = Path(args.out).expanduser()

    print(f"transcribing {audio.name} (model={args.model}) ...", file=sys.stderr)
    with tempfile.TemporaryDirectory() as tmp:
        try:
            result = transcribe(
                audio=audio,
                api_key=api_key,
                work_dir=Path(tmp),
                model=args.model,
                language=args.language,
                allow_silent=args.allow_silent,
            )
        except SilentAudioError as exc:
            # Deliberately fatal, and deliberately *before* anything is saved:
            # a transcript folder for a meeting that was never captured is worse
            # than no folder at all, because it looks like a record.
            print(f"error: {exc}", file=sys.stderr)
            print(
                f"       the audio is kept at {audio}; "
                "re-run with --allow-silent to transcribe it anyway",
                file=sys.stderr,
            )
            return EXIT_SILENT_AUDIO

        for warning in result.warnings:
            print(f"warning: {warning}", file=sys.stderr)

        # AI summary + metadata. Uses the same OpenAI key as transcription, so
        # it runs by default unless disabled with --no-summary.
        summary = None
        if args.summarize and summarize_mod.is_available():
            print(f"summarizing with {summarize_mod.DEFAULT_MODEL} ...", file=sys.stderr)
            try:
                summary = summarize_mod.summarize(result.text)
            except Exception as exc:  # non-fatal: transcript still saves
                print(f"warning: summary failed ({exc})", file=sys.stderr)

        dest = save(
            result=result,
            transcripts_dir=transcripts_dir,
            title=title,
            meeting_date=meeting_date,
            source_name=audio.name,
            language=args.language,
            summary=summary,
        )

    print(
        f"done: {result.n_chunks} chunk(s), {len(result.text.split())} words"
        + (" + summary" if summary else "")
        + f"\nsaved -> {dest}",
        file=sys.stderr,
    )
    print(dest)
    return 0


def _cmd_unindex(args: argparse.Namespace) -> int:
    transcripts_dir = Path(args.out).expanduser()
    # The app calls this after it has already trashed the folder, so a missing
    # entry means the manifest is already in the state we wanted — not a failure.
    if not unindex(transcripts_dir, args.slug):
        print(f"warning: slug not found in index: {args.slug}", file=sys.stderr)
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="meeting-transcriber")
    sub = parser.add_subparsers(dest="command", required=True)

    t = sub.add_parser("transcribe", help="transcribe an audio file")
    t.add_argument("audio", help="path to audio file (m4a, mp3, wav, ...)")
    t.add_argument("--title", help="meeting title (default: file name)")
    t.add_argument("--date", help="meeting date YYYY-MM-DD (default: today)")
    t.add_argument("--model", default="gpt-4o-transcribe", help="OpenAI model")
    t.add_argument("--language", help="ISO-639-1 hint, e.g. 'he' (default: auto)")
    t.add_argument(
        "--out",
        default="transcripts",
        help="transcripts output directory (default: ./transcripts)",
    )
    t.add_argument(
        "--no-summary",
        dest="summarize",
        action="store_false",
        help="skip the AI summary and save the transcript only",
    )
    t.add_argument(
        "--allow-silent",
        action="store_true",
        help="transcribe even if the recording has no audible audio "
        "(the result is usually hallucinated; the transcript is flagged)",
    )
    t.set_defaults(func=_cmd_transcribe, summarize=True, allow_silent=False)

    u = sub.add_parser(
        "unindex", help="remove a meeting's entry from index.json (folder untouched)"
    )
    u.add_argument("slug", help="meeting slug, e.g. 2026-01-01-standup")
    u.add_argument(
        "--out",
        default="transcripts",
        help="transcripts output directory (default: ./transcripts)",
    )
    u.set_defaults(func=_cmd_unindex)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
