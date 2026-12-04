from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

import numpy as np


@dataclass
class VADResult:
    level: float
    is_speech: bool
    segment_pcm: Optional[bytes] = None


class EnergyVAD:
    """Simple RMS energy VAD operating on 16kHz mono int16 PCM frames."""

    def __init__(
        self,
        sample_rate: int = 16000,
        energy_threshold: float = 0.014,
        silence_hangover_sec: float = 1.15,
        min_speech_sec: float = 0.35,
        max_segment_sec: float = 12.0,
    ) -> None:
        self.sample_rate = sample_rate
        self.energy_threshold = energy_threshold
        self.silence_hangover_bytes = int(sample_rate * 2 * silence_hangover_sec)
        self.min_speech_bytes = int(sample_rate * 2 * min_speech_sec)
        self.max_segment_bytes = int(sample_rate * 2 * max_segment_sec)

        self._in_speech = False
        self._buffer = bytearray()
        self._silence_bytes = 0

    def process(self, pcm_16k: bytes) -> VADResult:
        if not pcm_16k:
            return VADResult(level=0.0, is_speech=self._in_speech)

        samples = np.frombuffer(pcm_16k, dtype=np.int16).astype(np.float32) / 32768.0
        rms = float(np.sqrt(np.mean(np.square(samples)))) if samples.size else 0.0
        level = min(1.0, rms * 4.5)
        loud = rms >= self.energy_threshold

        emitted: Optional[bytes] = None

        if loud:
            self._in_speech = True
            self._silence_bytes = 0
            self._buffer.extend(pcm_16k)
        elif self._in_speech:
            self._buffer.extend(pcm_16k)
            self._silence_bytes += len(pcm_16k)
            if self._silence_bytes >= self.silence_hangover_bytes:
                if len(self._buffer) >= self.min_speech_bytes:
                    emitted = bytes(self._buffer)
                self._reset_buffer()

        if self._in_speech and len(self._buffer) >= self.max_segment_bytes:
            emitted = bytes(self._buffer)
            self._reset_buffer()

        return VADResult(level=level, is_speech=self._in_speech, segment_pcm=emitted)

    def flush(self) -> Optional[bytes]:
        if len(self._buffer) >= self.min_speech_bytes:
            data = bytes(self._buffer)
            self._reset_buffer()
            return data
        self._reset_buffer()
        return None

    def _reset_buffer(self) -> None:
        self._in_speech = False
        self._silence_bytes = 0
        self._buffer.clear()
