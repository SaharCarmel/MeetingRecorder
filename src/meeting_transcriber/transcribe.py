"""Core transcription pipeline: compress -> check -> chunk -> transcribe -> merge -> save.

Handles OpenAI's two hard limits transparently:
  * 25 MB per-file upload limit  -> we re-encode to mono 16 kHz MP3.
  * 1400 s (~23 min) per-request duration cap on the gpt-4o transcribe models
    -> we split long audio into chunks at natural silence points.

It also refuses to transcribe audio that contains nothing. The gpt-4o
transcribe models inherit Whisper's habit of *inventing* fluent sentences when
fed silence — a dead microphone yields a confident, plausible, entirely
fictional transcript rather than an error. Since the recorder cannot always
tell that CoreAudio handed it zeros (a mic held in hog mode by another process
starts cleanly and then delivers nothing), the level check has to live here too:
better a loud failure the user can act on than a fake meeting record.
"""

from __future__ import annotations

import json
import math
import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import requests

OPENAI_URL = "https://api.openai.com/v1/audio/transcriptions"

# gpt-4o-transcribe / -mini reject audio longer than 1400 s per request.
# We target a bit under that and cut at a silence boundary near the target.
MAX_CHUNK_SECONDS = 1400
TARGET_CHUNK_SECONDS = 1200

# Peak level (dBFS) below which we treat a recording as capturing nothing.
# For calibration: real meetings recorded on the built-in mic peak between
# -27 and 0 dBFS, while a mic that delivered pure digital silence measures
# -91 dBFS (the AAC decode floor). -50 sits in the wide, empty gap between.
SILENCE_PEAK_DBFS = -50.0

# Speech density (words per minute) below which a transcript is too sparse to
# be a real recording of a meeting. Conversation runs 100-150 wpm; the silent
# recordings that motivated this check produced 0.3 wpm of hallucinated text.
# This is a *warning*, not a rejection: a genuinely near-silent meeting is
# possible, and the user should get to see it flagged rather than lost.
LOW_SPEECH_WPM = 10.0


class SilentAudioError(RuntimeError):
    """Raised when a recording contains no audible audio.

    Carries the measured levels so the caller can tell the user *why* their
    meeting is gone — the actionable part is almost always "the microphone was
    not delivering audio", not anything about transcription.
    """

    def __init__(self, levels: AudioLevels, duration_seconds: float) -> None:
        self.levels = levels
        self.duration_seconds = duration_seconds
        super().__init__(
            f"recording contains no audible audio: peak {levels.peak_dbfs_text} "
            f"over {duration_seconds / 60:.0f} min "
            f"(silence threshold {SILENCE_PEAK_DBFS:.0f} dBFS). "
            "The microphone captured nothing — check that the right input device "
            "is selected and that no other app is holding it exclusively."
        )


@dataclass
class AudioLevels:
    """Peak and mean loudness of a recording, in dBFS (0 = full scale)."""

    peak_dbfs: float
    mean_dbfs: float

    @property
    def is_silent(self) -> bool:
        return self.peak_dbfs <= SILENCE_PEAK_DBFS

    @property
    def peak_dbfs_text(self) -> str:
        return "-inf dBFS" if math.isinf(self.peak_dbfs) else f"{self.peak_dbfs:.1f} dBFS"


@dataclass
class TranscriptionResult:
    text: str
    duration_seconds: float
    model: str
    n_chunks: int
    chunk_texts: list[str] = field(default_factory=list)
    levels: AudioLevels | None = None
    #: Human-readable quality problems worth surfacing next to the transcript.
    warnings: list[str] = field(default_factory=list)

    @property
    def words_per_minute(self) -> float:
        minutes = self.duration_seconds / 60
        return len(self.text.split()) / minutes if minutes > 0 else 0.0


def _run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(f"command failed: {' '.join(cmd)}\n{proc.stderr}")
    return proc.stdout


def probe_duration(audio: Path) -> float:
    """Return audio duration in seconds via ffprobe."""
    out = _run(
        [
            "ffprobe", "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            str(audio),
        ]
    )
    return float(out.strip())


def compress(audio: Path, out_dir: Path) -> Path:
    """Re-encode to mono 16 kHz MP3 (the rate these models use internally).

    This is what keeps files under the 25 MB upload cap without hurting
    speech-recognition quality.
    """
    out = out_dir / f"{audio.stem}.16k.mp3"
    _run(
        [
            "ffmpeg", "-y", "-i", str(audio),
            "-ac", "1", "-ar", "16000", "-b:a", "64k",
            str(out), "-loglevel", "error",
        ]
    )
    return out


_VOLUME_RE = re.compile(r"(max|mean)_volume:\s*(-?[\d.]+|-inf)\s*dB")


def measure_levels(audio: Path) -> AudioLevels:
    """Return peak/mean loudness of `audio` via ffmpeg's `volumedetect`.

    One extra decode pass over an already-compressed 16 kHz mono file — cheap
    next to the network round-trips it can save.
    """
    proc = subprocess.run(
        ["ffmpeg", "-hide_banner", "-i", str(audio), "-af", "volumedetect", "-f", "null", "-"],
        capture_output=True,
        text=True,
    )
    found: dict[str, float] = {}
    for match in _VOLUME_RE.finditer(proc.stderr):
        found[match.group(1)] = -math.inf if match.group(2) == "-inf" else float(match.group(2))

    # If volumedetect produced nothing we cannot prove the audio is silent, and
    # guessing "silent" would throw away a real meeting. Fail open.
    if "max" not in found:
        return AudioLevels(peak_dbfs=0.0, mean_dbfs=0.0)
    return AudioLevels(peak_dbfs=found["max"], mean_dbfs=found.get("mean", found["max"]))


def _silence_points(audio: Path, lo: float, hi: float) -> list[float]:
    """Silence-end timestamps within [lo, hi], for clean split boundaries."""
    proc = subprocess.run(
        [
            "ffmpeg", "-i", str(audio),
            "-af", "silencedetect=noise=-30dB:d=0.4",
            "-f", "null", "-",
        ],
        capture_output=True, text=True,
    )
    points: list[float] = []
    for line in proc.stderr.splitlines():
        if "silence_end" in line:
            try:
                ts = float(line.split("silence_end:")[1].split()[0])
            except (IndexError, ValueError):
                continue
            if lo <= ts <= hi:
                points.append(ts)
    return points


def split_at_silence(audio: Path, out_dir: Path, duration: float) -> list[Path]:
    """Split audio into <=MAX_CHUNK_SECONDS pieces, cutting at silences."""
    if duration <= MAX_CHUNK_SECONDS:
        return [audio]

    boundaries: list[float] = [0.0]
    cursor = 0.0
    while duration - cursor > MAX_CHUNK_SECONDS:
        target = cursor + TARGET_CHUNK_SECONDS
        window = _silence_points(audio, target - 60, min(target + 120, cursor + MAX_CHUNK_SECONDS))
        cut = min(window, key=lambda t: abs(t - target)) if window else target
        boundaries.append(cut)
        cursor = cut
    boundaries.append(duration)

    chunks: list[Path] = []
    for i in range(len(boundaries) - 1):
        start, end = boundaries[i], boundaries[i + 1]
        out = out_dir / f"{audio.stem}.chunk{i}.mp3"
        _run(
            [
                "ffmpeg", "-y", "-i", str(audio),
                "-ss", f"{start}", "-to", f"{end}",
                "-c", "copy", str(out), "-loglevel", "error",
            ]
        )
        chunks.append(out)
    return chunks


def transcribe_file(chunk: Path, api_key: str, model: str, language: str | None) -> str:
    """Send one chunk to OpenAI and return its text."""
    data = {"model": model, "response_format": "json"}
    if language:
        data["language"] = language
    with chunk.open("rb") as fh:
        resp = requests.post(
            OPENAI_URL,
            headers={"Authorization": f"Bearer {api_key}"},
            data=data,
            files={"file": (chunk.name, fh, "audio/mpeg")},
            timeout=600,
        )
    if resp.status_code != 200:
        raise RuntimeError(f"OpenAI {resp.status_code}: {resp.text}")
    return resp.json()["text"].strip()


def transcribe(
    audio: Path,
    api_key: str,
    work_dir: Path,
    model: str = "gpt-4o-transcribe",
    language: str | None = None,
    allow_silent: bool = False,
) -> TranscriptionResult:
    """Full pipeline for one audio file.

    Raises ``SilentAudioError`` before spending a single API call if the
    recording captured nothing, unless `allow_silent` overrides the check.
    """
    work_dir.mkdir(parents=True, exist_ok=True)
    compressed = compress(audio, work_dir)
    duration = probe_duration(compressed)

    levels = measure_levels(compressed)
    warnings: list[str] = []
    if levels.is_silent:
        if not allow_silent:
            raise SilentAudioError(levels, duration)
        warnings.append(
            f"Audio is effectively silent (peak {levels.peak_dbfs_text}); "
            "any transcript below is likely model hallucination."
        )

    chunks = split_at_silence(compressed, work_dir, duration)
    texts = [transcribe_file(c, api_key, model, language) for c in chunks]

    result = TranscriptionResult(
        text="\n\n".join(texts),
        duration_seconds=duration,
        model=model,
        n_chunks=len(chunks),
        chunk_texts=texts,
        levels=levels,
        warnings=warnings,
    )

    # Audible but near-empty: the level gate cannot catch a mic that picks up
    # only room noise, so also judge the transcript by its own density.
    if duration >= 60 and result.words_per_minute < LOW_SPEECH_WPM:
        result.warnings.append(
            f"Only {result.words_per_minute:.1f} words/minute transcribed over "
            f"{duration / 60:.0f} min (normal speech is 100-150). The recording may "
            "have captured little or no speech, and sparse output from these models "
            "is often invented rather than heard."
        )

    return result
