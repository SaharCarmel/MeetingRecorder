"""Core transcription pipeline: compress -> chunk -> transcribe -> merge -> save.

Handles OpenAI's two hard limits transparently:
  * 25 MB per-file upload limit  -> we re-encode to mono 16 kHz MP3.
  * 1400 s (~23 min) per-request duration cap on the gpt-4o transcribe models
    -> we split long audio into chunks at natural silence points.
"""

from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import requests

OPENAI_URL = "https://api.openai.com/v1/audio/transcriptions"

# gpt-4o-transcribe / -mini reject audio longer than 1400 s per request.
# We target a bit under that and cut at a silence boundary near the target.
MAX_CHUNK_SECONDS = 1400
TARGET_CHUNK_SECONDS = 1200


@dataclass
class TranscriptionResult:
    text: str
    duration_seconds: float
    model: str
    n_chunks: int
    chunk_texts: list[str] = field(default_factory=list)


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
) -> TranscriptionResult:
    """Full pipeline for one audio file."""
    work_dir.mkdir(parents=True, exist_ok=True)
    compressed = compress(audio, work_dir)
    duration = probe_duration(compressed)
    chunks = split_at_silence(compressed, work_dir, duration)

    texts = [transcribe_file(c, api_key, model, language) for c in chunks]
    return TranscriptionResult(
        text="\n\n".join(texts),
        duration_seconds=duration,
        model=model,
        n_chunks=len(chunks),
        chunk_texts=texts,
    )
