"""Agent-friendly transcript storage.

Layout (predictable, greppable, self-describing) so any agent can discover and
read meetings without bespoke logic:

    transcripts/
      index.json                        # manifest of every meeting
      <YYYY-MM-DD-slug>/
        transcript.md                   # human + agent readable, YAML frontmatter
        transcript.txt                  # plain text
        metadata.json                   # structured metadata
"""

from __future__ import annotations

import fcntl
import json
import math
import os
import re
import tempfile
from pathlib import Path

from .summarize import MeetingSummary, render_markdown
from .transcribe import TranscriptionResult


def slugify(title: str) -> str:
    s = re.sub(r"[^\w\s-]", "", title.lower()).strip()
    return re.sub(r"[\s_]+", "-", s) or "meeting"


def _claim_dest(transcripts_dir: Path, slug: str) -> tuple[Path, str]:
    """Reserve a folder for this meeting, returning `(path, final_slug)`.

    The slug is `<date>-<title>`, and the title usually comes from the AI
    summary — so two meetings recorded on the same day can easily resolve to the
    same name and the second would silently overwrite the first. Back-to-back
    meetings transcribe in parallel, so this is a race between processes, not
    just a naming clash: the folder is claimed with a bare `mkdir`, which is
    atomic, and a loser simply tries the next suffix.
    """
    transcripts_dir.mkdir(parents=True, exist_ok=True)
    candidate = slug
    n = 1
    while True:
        dest = transcripts_dir / candidate
        try:
            dest.mkdir()
            return dest, candidate
        except FileExistsError:
            n += 1
            candidate = f"{slug}-{n}"


def _human_duration(seconds: float) -> str:
    m, s = divmod(int(round(seconds)), 60)
    return f"{m}m{s:02d}s"


def save(
    result: TranscriptionResult,
    transcripts_dir: Path,
    title: str,
    meeting_date: str,
    source_name: str,
    language: str | None,
    summary: MeetingSummary | None = None,
) -> Path:
    # An AI summary may propose a better title; prefer it for the folder/slug.
    display_title = summary.title if summary else title
    dest, slug = _claim_dest(transcripts_dir, f"{meeting_date}-{slugify(display_title)}")

    (dest / "transcript.txt").write_text(result.text + "\n", encoding="utf-8")

    metadata = {
        "title": display_title,
        "slug": slug,
        "date": meeting_date,
        "source_audio": source_name,
        "duration_seconds": round(result.duration_seconds, 2),
        "duration_human": _human_duration(result.duration_seconds),
        "language": language or "auto",
        "transcription": {
            "provider": "openai",
            "model": result.model,
            "chunks": result.n_chunks,
        },
        "word_count": len(result.text.split()),
        "words_per_minute": round(result.words_per_minute, 1),
        "speakers": "not diarized",
    }
    # Recorded so a thin transcript can be diagnosed after the fact — without
    # levels there is no way to tell "nobody spoke" from "the mic was dead".
    if result.levels is not None:
        metadata["audio_levels"] = {
            "peak_dbfs": None if math.isinf(result.levels.peak_dbfs) else result.levels.peak_dbfs,
            "mean_dbfs": None if math.isinf(result.levels.mean_dbfs) else result.levels.mean_dbfs,
        }
    if result.warnings:
        metadata["quality_warnings"] = result.warnings
    if summary:
        metadata["summary"] = {
            "model": summary.model,
            "text": summary.summary,
            "topics": summary.topics,
            "decisions": summary.decisions,
            "action_items": summary.action_items,
            "participants_estimate": summary.participants_estimate,
            "languages": summary.languages,
        }
        (dest / "summary.md").write_text(render_markdown(summary), encoding="utf-8")
    (dest / "metadata.json").write_text(
        json.dumps(metadata, ensure_ascii=False, indent=2), encoding="utf-8"
    )

    frontmatter = (
        "---\n"
        f"title: {display_title}\n"
        f"date: {meeting_date}\n"
        f"duration: {metadata['duration_human']}\n"
        f"language: {metadata['language']}\n"
        f"model: {result.model}\n"
        f"word_count: {metadata['word_count']}\n"
        "speakers: not diarized\n"
        f"has_summary: {'true' if summary else 'false'}\n"
        f"quality_ok: {'false' if result.warnings else 'true'}\n"
        "---\n\n"
    )
    # An agent reading only `transcript.md` must not be able to mistake a
    # doubtful transcript for a faithful one, so the warning goes above the text
    # rather than only into metadata.json.
    banner = ""
    if result.warnings:
        bullets = "\n".join(f"> - {w}" for w in result.warnings)
        banner = (
            "> [!WARNING]\n"
            "> **This transcript may not reflect what was said.**\n"
            f"{bullets}\n\n"
        )
    md = f"{frontmatter}# {display_title}\n\n{banner}## Transcript\n\n{result.text}\n"
    (dest / "transcript.md").write_text(md, encoding="utf-8")

    _update_index(transcripts_dir, metadata)
    return dest


def _atomic_write_json(path: Path, payload) -> None:
    """Write JSON so readers see either the old file or the new one, never a
    half-written one: fill a temp file in the same directory, then `os.replace`
    (atomic within a filesystem)."""
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False, indent=2)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def _update_index(transcripts_dir: Path, metadata: dict) -> None:
    """Add (or replace) this meeting's entry in `index.json`.

    The app transcribes meetings in parallel, so several engine processes can
    reach this read-modify-write at the same moment and lose each other's
    entries. The whole sequence therefore runs under an exclusive `flock` on a
    sibling lock file, and the result is swapped in atomically.
    """
    transcripts_dir.mkdir(parents=True, exist_ok=True)
    index_path = transcripts_dir / "index.json"
    # Dot-prefixed so the app's library scan (which skips hidden files) ignores it.
    lock_path = transcripts_dir / ".index.lock"

    entry = {
        "slug": metadata["slug"],
        "title": metadata["title"],
        "date": metadata["date"],
        "duration": metadata["duration_human"],
        "language": metadata["language"],
        "word_count": metadata["word_count"],
        "path": f"{metadata['slug']}/transcript.md",
    }
    if "summary" in metadata:
        entry["summary"] = metadata["summary"]["text"]
        entry["summary_path"] = f"{metadata['slug']}/summary.md"
    if "quality_warnings" in metadata:
        entry["quality_warnings"] = metadata["quality_warnings"]

    with lock_path.open("w") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        try:
            entries = []
            if index_path.exists():
                try:
                    entries = json.loads(index_path.read_text(encoding="utf-8"))
                except json.JSONDecodeError:
                    # A manifest damaged by an older, unlocked writer shouldn't
                    # stop this meeting from being filed.
                    entries = []
            entries = [e for e in entries if e["slug"] != metadata["slug"]]
            entries.append(entry)
            entries.sort(key=lambda e: (e["date"], e["slug"]), reverse=True)
            _atomic_write_json(index_path, entries)
        finally:
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)


def unindex(transcripts_dir: Path, slug: str) -> bool:
    """Drop this meeting's entry from `index.json`, returning whether it was there.

    Deliberately leaves the meeting folder alone: the app moves it to the Trash
    itself, and having two components delete the same directory turns an ordinary
    delete into a double-delete race. The manifest is this module's business, the
    folder is the app's.

    Same locking rationale as `_update_index` — a transcription finishing in
    another engine process can be mid read-modify-write, and without the shared
    exclusive `flock` one of the two writes would simply vanish.
    """
    index_path = transcripts_dir / "index.json"
    if not index_path.exists():
        # Nothing to unindex, and no reason to conjure a manifest just to say so.
        return False
    lock_path = transcripts_dir / ".index.lock"

    with lock_path.open("w") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        try:
            try:
                entries = json.loads(index_path.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                # A damaged manifest is the app's problem to notice, not a reason
                # to raise at a caller who has already trashed the folder.
                return False
            remaining = [e for e in entries if e.get("slug") != slug]
            if len(remaining) == len(entries):
                return False
            _atomic_write_json(index_path, remaining)
            return True
        finally:
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)
