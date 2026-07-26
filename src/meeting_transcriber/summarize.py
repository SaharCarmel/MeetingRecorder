"""Optional AI summary + metadata extraction via OpenAI GPT-5.6 Luna.

Runs on the same `OPENAI_API_KEY` as transcription — there is no second
provider and no second key to configure. Uses Structured Outputs (a strict
JSON schema) so the model returns a validated object rather than prose we'd
have to parse.

Talks to the REST API with `requests`, matching `transcribe.py`, so the engine
keeps a single dependency and freezes cleanly into the shipped binary.

Cost is negligible: a ~2,500-word transcript is well under 5k input tokens, so
a summary costs well under a US cent on Luna ($1 / $6 per 1M tokens).
"""

from __future__ import annotations

import json
import os
from dataclasses import dataclass

import requests

OPENAI_URL = "https://api.openai.com/v1/chat/completions"

# GPT-5.6 Luna — the fast, low-cost tier of the GPT-5.6 family. Note that the
# bare `gpt-5.6` alias routes to Sol, so the tier has to be named explicitly.
DEFAULT_MODEL = "gpt-5.6-luna"

# Luna spends reasoning tokens before the visible answer, and they come out of
# the same budget, so this is deliberately well above the size of the payload.
MAX_OUTPUT_TOKENS = 4000

# Structured Outputs in strict mode requires every property to be listed in
# `required` and `additionalProperties: false`. Fields that may legitimately be
# unknown are typed as nullable rather than omitted.
_SUMMARY_SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "properties": {
        "title": {
            "type": "string",
            "description": "A concise, descriptive meeting title (max ~8 words).",
        },
        "summary": {
            "type": "string",
            "description": "A 3-6 sentence plain-language summary of the meeting.",
        },
        "topics": {
            "type": "array",
            "items": {"type": "string"},
            "description": "Key topics discussed (3-8 short phrases).",
        },
        "decisions": {
            "type": "array",
            "items": {"type": "string"},
            "description": "Concrete decisions reached. Empty if none.",
        },
        "action_items": {
            "type": "array",
            "items": {"type": "string"},
            "description": "Follow-up tasks or next steps. Empty if none.",
        },
        "participants_estimate": {
            "type": ["integer", "null"],
            "description": "Best estimate of the number of distinct speakers, or null.",
        },
        "languages": {
            "type": "array",
            "items": {"type": "string"},
            "description": "Languages present, e.g. ['Hebrew', 'English'].",
        },
    },
    "required": [
        "title",
        "summary",
        "topics",
        "decisions",
        "action_items",
        "participants_estimate",
        "languages",
    ],
}

_PROMPT = (
    "Summarize this meeting transcript. It may be multilingual; write the "
    "summary and all fields in English. Be faithful and specific — capture the "
    "real substance, not generic filler.\n\nTRANSCRIPT:\n"
)


@dataclass
class MeetingSummary:
    title: str
    summary: str
    topics: list[str]
    decisions: list[str]
    action_items: list[str]
    participants_estimate: int | None
    languages: list[str]
    model: str


def is_available() -> bool:
    """True if an OpenAI key is present, so summarization can run."""
    return bool(os.environ.get("OPENAI_API_KEY"))


def summarize(transcript: str, model: str = DEFAULT_MODEL) -> MeetingSummary:
    """Summarize a transcript with GPT-5.6 Luna, returning structured metadata.

    Raises RuntimeError if no key is configured or the model declines to answer.
    """
    api_key = os.environ.get("OPENAI_API_KEY")
    if not api_key:
        raise RuntimeError("OPENAI_API_KEY is not set; cannot summarize.")

    resp = requests.post(
        OPENAI_URL,
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        },
        json={
            "model": model,
            "max_completion_tokens": MAX_OUTPUT_TOKENS,
            "messages": [{"role": "user", "content": _PROMPT + transcript}],
            "response_format": {
                "type": "json_schema",
                "json_schema": {
                    "name": "meeting_summary",
                    "strict": True,
                    "schema": _SUMMARY_SCHEMA,
                },
            },
        },
        timeout=300,
    )
    if resp.status_code != 200:
        raise RuntimeError(f"OpenAI {resp.status_code}: {resp.text}")

    message = resp.json()["choices"][0]["message"]
    if message.get("refusal"):
        raise RuntimeError(f"Model refused to summarize: {message['refusal']}")

    content = message.get("content")
    if not content:
        # Reasoning models can exhaust the token budget before emitting the
        # answer; say so plainly instead of failing on an empty JSON parse.
        raise RuntimeError("Model returned no summary (output token budget exhausted?).")

    data = json.loads(content)

    return MeetingSummary(
        title=data["title"],
        summary=data["summary"],
        topics=data.get("topics", []),
        decisions=data.get("decisions", []),
        action_items=data.get("action_items", []),
        participants_estimate=data.get("participants_estimate"),
        languages=data.get("languages", []),
        model=model,
    )


def render_markdown(s: MeetingSummary) -> str:
    """Render a MeetingSummary as an agent- and human-friendly summary.md."""
    def bullets(items: list[str]) -> str:
        return "\n".join(f"- {i}" for i in items) if items else "- _none_"

    langs = ", ".join(s.languages) if s.languages else "unknown"
    parts = s.participants_estimate if s.participants_estimate is not None else "unknown"
    return (
        f"---\n"
        f"summary_model: {s.model}\n"
        f"participants_estimate: {parts}\n"
        f"languages: {langs}\n"
        f"---\n\n"
        f"# {s.title}\n\n"
        f"## Summary\n\n{s.summary}\n\n"
        f"## Topics\n\n{bullets(s.topics)}\n\n"
        f"## Decisions\n\n{bullets(s.decisions)}\n\n"
        f"## Action items\n\n{bullets(s.action_items)}\n"
    )
