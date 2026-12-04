from __future__ import annotations

import asyncio
import importlib.util
import logging
from typing import Optional

import numpy as np

from app.audio.vad import EnergyVAD
from app.config import get_whisper_cache_dir
from app.stt.base import STTEngine, TranscriptCallback, TranscriptEvent

logger = logging.getLogger(__name__)


class FasterWhisperEngine(STTEngine):
    name = "faster_whisper"

    def __init__(
        self,
        model_size: str = "base.en",
        device_preference: str = "auto",
    ) -> None:
        self.model_size = model_size
        self.device_preference = device_preference
        self._vad = EnergyVAD()
        self._queue: asyncio.Queue[Optional[bytes]] = asyncio.Queue(maxsize=16)
        self._worker_task: Optional[asyncio.Task] = None
        self._on_transcript: Optional[TranscriptCallback] = None
        self._model = None
        self._running = False

    def is_available(self) -> tuple[bool, str]:
        if importlib.util.find_spec("faster_whisper") is None:
            return (
                False,
                "faster-whisper is not installed. Install requirements-windows.txt or requirements-macos.txt, or switch to Deepgram.",
            )
        return True, "faster-whisper ready"

    def _resolve_device_and_compute(self) -> tuple[str, str]:
        pref = (self.device_preference or "auto").lower()
        if pref == "cuda":
            return "cuda", "float16"
        if pref == "cpu":
            return "cpu", "int8"

        # Auto-detect CUDA via ctranslate2 if installed
        try:
            import ctranslate2
            if ctranslate2.get_cuda_device_count() > 0:
                return "cuda", "float16"
        except Exception:
            pass
        return "cpu", "int8"

    def _load_model_sync(self):
        if self._model is not None:
            return self._model
        from faster_whisper import WhisperModel
        device, compute_type = self._resolve_device_and_compute()
        download_root = str(get_whisper_cache_dir())
        logger.info(
            "Loading faster-whisper model=%s device=%s compute_type=%s cache=%s",
            self.model_size,
            device,
            compute_type,
            download_root,
        )
        self._model = WhisperModel(
            self.model_size,
            device=device,
            compute_type=compute_type,
            download_root=download_root,
        )
        return self._model

    def _transcribe_sync(self, pcm_16k: bytes) -> str:
        model = self._load_model_sync()
        audio_f32 = np.frombuffer(pcm_16k, dtype=np.int16).astype(np.float32) / 32768.0
        segments, _ = model.transcribe(
            audio_f32,
            language="en",
            vad_filter=True,
            beam_size=1,
            condition_on_previous_text=False,
        )
        parts = [seg.text.strip() for seg in segments if seg.text and seg.text.strip()]
        return " ".join(parts).strip()

    async def start(self, on_transcript: TranscriptCallback) -> None:
        ok, reason = self.is_available()
        if not ok:
            raise RuntimeError(reason)
        self._on_transcript = on_transcript
        self._running = True
        self._queue = asyncio.Queue(maxsize=16)
        self._worker_task = asyncio.create_task(self._worker())

    async def _worker(self) -> None:
        while self._running:
            pcm = await self._queue.get()
            if pcm is None:
                break
            try:
                text = await asyncio.to_thread(self._transcribe_sync, pcm)
                if text and self._on_transcript:
                    await self._on_transcript(TranscriptEvent(text=text, is_final=True))
            except Exception as exc:
                logger.warning("faster-whisper transcription error: %s", exc)

    async def push_audio(self, pcm_16k: bytes) -> None:
        if not self._running:
            return
        vad_res = self._vad.process(pcm_16k)
        if vad_res.segment_pcm:
            try:
                self._queue.put_nowait(vad_res.segment_pcm)
            except asyncio.QueueFull:
                logger.warning("Whisper audio queue full; dropping oldest segment")

    async def stop(self) -> None:
        self._running = False
        trailing = self._vad.flush()
        if trailing and self._on_transcript:
            try:
                text = await asyncio.to_thread(self._transcribe_sync, trailing)
                if text:
                    await self._on_transcript(TranscriptEvent(text=text, is_final=True))
            except Exception:
                pass
        try:
            self._queue.put_nowait(None)
        except asyncio.QueueFull:
            pass
        if self._worker_task:
            await self._worker_task
            self._worker_task = None
