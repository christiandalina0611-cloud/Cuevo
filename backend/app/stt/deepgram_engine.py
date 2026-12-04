from __future__ import annotations

import asyncio
import json
import logging
from typing import Optional

import websockets

from app.stt.base import STTEngine, TranscriptCallback, TranscriptEvent

logger = logging.getLogger(__name__)


class DeepgramEngine(STTEngine):
    name = "deepgram"

    def __init__(self, api_key: str) -> None:
        self.api_key = api_key.strip()
        self._ws = None
        self._on_transcript: Optional[TranscriptCallback] = None
        self._recv_task: Optional[asyncio.Task] = None
        self._running = False

    def is_available(self) -> tuple[bool, str]:
        if not self.api_key:
            return False, "Deepgram API key is missing in Settings."
        return True, "Deepgram WebSocket ready"

    async def start(self, on_transcript: TranscriptCallback) -> None:
        ok, reason = self.is_available()
        if not ok:
            raise RuntimeError(reason)

        self._on_transcript = on_transcript
        url = (
            "wss://api.deepgram.com/v1/listen"
            "?model=nova-2&encoding=linear16&sample_rate=16000&channels=1"
            "&interim_results=true&endpointing=400&smart_format=true"
        )
        self._ws = await websockets.connect(
            url,
            additional_headers={"Authorization": f"Token {self.api_key}"},
        )
        self._running = True
        self._recv_task = asyncio.create_task(self._receive_loop())

    async def _receive_loop(self) -> None:
        assert self._ws is not None
        try:
            async for raw_msg in self._ws:
                if not self._running:
                    break
                if not isinstance(raw_msg, str):
                    continue
                payload = json.loads(raw_msg)
                channel = payload.get("channel") or {}
                alts = channel.get("alternatives") or []
                if not alts:
                    continue
                transcript = (alts[0].get("transcript") or "").strip()
                if not transcript:
                    continue
                is_final = bool(payload.get("is_final", False))
                if self._on_transcript:
                    await self._on_transcript(
                        TranscriptEvent(text=transcript, is_final=is_final)
                    )
        except Exception as exc:
            if self._running:
                logger.warning("Deepgram receive loop ended: %s", exc)

    async def push_audio(self, pcm_16k: bytes) -> None:
        if self._running and self._ws is not None and pcm_16k:
            try:
                await self._ws.send(pcm_16k)
            except Exception as exc:
                logger.warning("Deepgram send error: %s", exc)

    async def stop(self) -> None:
        self._running = False
        ws = self._ws
        self._ws = None
        if ws is not None:
            try:
                await ws.send(json.dumps({"type": "CloseStream"}))
                await ws.close()
            except Exception:
                pass
        if self._recv_task is not None:
            self._recv_task.cancel()
            try:
                await self._recv_task
            except BaseException:
                pass
            self._recv_task = None
