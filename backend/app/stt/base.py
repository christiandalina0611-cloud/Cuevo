from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from typing import Awaitable, Callable

from app.models import new_id, utc_now_iso


@dataclass
class TranscriptEvent:
    text: str
    is_final: bool = True
    id: str = field(default_factory=lambda: new_id("tr"))
    timestamp: str = field(default_factory=utc_now_iso)


TranscriptCallback = Callable[[TranscriptEvent], Awaitable[None]]


class STTEngine(ABC):
    name: str = "base"

    @abstractmethod
    def is_available(self) -> tuple[bool, str]:
        """Return whether the engine is ready to run and a human-readable reason if not."""

    @abstractmethod
    async def start(self, on_transcript: TranscriptCallback) -> None:
        """Start engine workers / connections."""

    @abstractmethod
    async def push_audio(self, pcm_16k: bytes) -> None:
        """Push 16kHz mono int16 PCM audio bytes."""

    @abstractmethod
    async def stop(self) -> None:
        """Stop engine cleanly and flush any pending audio."""
