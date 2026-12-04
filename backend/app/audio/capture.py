from __future__ import annotations

import asyncio
import logging
import platform
import threading
import time
from typing import Callable, Optional

import numpy as np

from app.models import AudioDeviceInfo

logger = logging.getLogger(__name__)


def convert_pcm_to_16k_mono(
    raw_bytes: bytes,
    src_rate: int,
    channels: int,
    is_float32: bool = False,
) -> bytes:
    if not raw_bytes:
        return b""

    if is_float32:
        arr = np.frombuffer(raw_bytes, dtype=np.float32)
    else:
        arr = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0

    if channels > 1:
        usable = (arr.size // channels) * channels
        if usable == 0:
            return b""
        arr = arr[:usable].reshape(-1, channels).mean(axis=1)

    if arr.size == 0:
        return b""

    if src_rate != 16000 and src_rate > 0:
        target_len = max(1, int(round(arr.size * 16000.0 / src_rate)))
        x_old = np.linspace(0.0, 1.0, num=arr.size, endpoint=False)
        x_new = np.linspace(0.0, 1.0, num=target_len, endpoint=False)
        arr = np.interp(x_new, x_old, arr)

    clipped = np.clip(arr, -1.0, 1.0)
    pcm_i16 = (clipped * 32767.0).astype(np.int16)
    return pcm_i16.tobytes()


class AudioCaptureManager:
    """Captures system loopback audio via pyaudiowpatch (Windows) or sounddevice (macOS/Linux)."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._running = False
        self._active_device: Optional[AudioDeviceInfo] = None
        self._stop_event = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._sd_stream = None
        self._last_level_ts = 0.0
        self._backend_name = self._detect_backend()

    @staticmethod
    def _detect_backend() -> str:
        if platform.system() == "Windows":
            try:
                import pyaudiowpatch  # noqa: F401
                return "pyaudiowpatch"
            except Exception:
                pass
        try:
            import sounddevice  # noqa: F401
            return "sounddevice"
        except Exception:
            pass
        return "none"

    @property
    def backend(self) -> str:
        return self._backend_name

    @property
    def is_running(self) -> bool:
        with self._lock:
            return self._running

    @property
    def active_device(self) -> Optional[AudioDeviceInfo]:
        with self._lock:
            return self._active_device

    def list_devices(self) -> list[AudioDeviceInfo]:
        if self._backend_name == "pyaudiowpatch":
            return self._list_wasapi_devices()
        if self._backend_name == "sounddevice":
            return self._list_sounddevice_inputs()
        return []

    def get_default_device(self) -> Optional[AudioDeviceInfo]:
        devices = self.list_devices()
        for dev in devices:
            if dev.is_default:
                return dev
        for dev in devices:
            if dev.is_loopback:
                return dev
        return devices[0] if devices else None

    def _list_wasapi_devices(self) -> list[AudioDeviceInfo]:
        devices: list[AudioDeviceInfo] = []
        try:
            import pyaudiowpatch as pyaudio
            with pyaudio.PyAudio() as p:
                default_idx: Optional[int] = None
                try:
                    default_loop = p.get_default_wasapi_loopback()
                    default_idx = int(default_loop["index"])
                except Exception:
                    default_idx = None

                for info in p.get_loopback_device_info_generator():
                    idx = int(info["index"])
                    devices.append(
                        AudioDeviceInfo(
                            id=f"wasapi:{idx}",
                            name=f"{info['name']} [Loopback]",
                            backend="pyaudiowpatch",
                            is_loopback=True,
                            is_default=(idx == default_idx),
                            sample_rate=int(info.get("defaultSampleRate", 48000)),
                            channels=max(1, int(info.get("maxInputChannels", 2))),
                        )
                    )
        except Exception as exc:
            logger.warning("Failed enumerating WASAPI loopback devices: %s", exc)
        return devices

    def _list_sounddevice_inputs(self) -> list[AudioDeviceInfo]:
        devices: list[AudioDeviceInfo] = []
        try:
            import sounddevice as sd
            raw_list = sd.query_devices()
            default_in = sd.default.device[0] if sd.default.device else None
            virtual_keywords = ("blackhole", "loopback", "soundflower", "monitor", "stereo mix")
            has_virtual = False
            for idx, info in enumerate(raw_list):
                max_in = int(info.get("max_input_channels", 0))
                if max_in <= 0:
                    continue
                name = str(info.get("name", f"Input {idx}"))
                is_loop = any(k in name.lower() for k in virtual_keywords)
                if is_loop:
                    has_virtual = True
                devices.append(
                    AudioDeviceInfo(
                        id=f"sd:{idx}",
                        name=name,
                        backend="sounddevice",
                        is_loopback=is_loop,
                        is_default=(is_loop and not has_virtual) or (idx == default_in),
                        sample_rate=int(info.get("default_samplerate", 48000)),
                        channels=min(2, max_in),
                    )
                )
            # Prioritize loopback devices first
            devices.sort(key=lambda d: (not d.is_loopback, not d.is_default, d.name))
            if devices and not any(d.is_default for d in devices):
                devices[0].is_default = True
        except Exception as exc:
            logger.warning("Failed enumerating sounddevice inputs: %s", exc)
        return devices

    def start(
        self,
        device_id: Optional[str],
        on_pcm_16k: Callable[[bytes], None],
        on_level: Callable[[float], None],
        loop: Optional[asyncio.AbstractEventLoop] = None,
    ) -> AudioDeviceInfo:
        self.stop()

        devices = self.list_devices()
        if not devices:
            raise RuntimeError(
                "No system loopback or audio input devices detected on this machine."
            )

        selected: Optional[AudioDeviceInfo] = None
        if device_id:
            selected = next((d for d in devices if d.id == device_id), None)
        if selected is None:
            selected = self.get_default_device() or devices[0]

        def emit_pcm(pcm: bytes) -> None:
            if loop and not loop.is_closed():
                loop.call_soon_threadsafe(on_pcm_16k, pcm)
            else:
                on_pcm_16k(pcm)

        def emit_level(pcm: bytes) -> None:
            now = time.monotonic()
            if now - self._last_level_ts < 0.065:
                return
            self._last_level_ts = now
            samples = np.frombuffer(pcm, dtype=np.int16).astype(np.float32) / 32768.0
            rms = float(np.sqrt(np.mean(np.square(samples)))) if samples.size else 0.0
            lvl = min(1.0, rms * 4.5)
            if loop and not loop.is_closed():
                loop.call_soon_threadsafe(on_level, lvl)
            else:
                on_level(lvl)

        with self._lock:
            self._stop_event.clear()
            self._active_device = selected
            self._running = True

        if selected.backend == "pyaudiowpatch":
            self._thread = threading.Thread(
                target=self._run_wasapi_loop,
                args=(selected, emit_pcm, emit_level),
                daemon=True,
                name="cuevo-wasapi-capture",
            )
            self._thread.start()
        elif selected.backend == "sounddevice":
            self._start_sounddevice_stream(selected, emit_pcm, emit_level)
        else:
            self.stop()
            raise RuntimeError(f"Unsupported audio backend: {selected.backend}")

        return selected

    def _run_wasapi_loop(
        self,
        device: AudioDeviceInfo,
        emit_pcm: Callable[[bytes], None],
        emit_level: Callable[[bytes], None],
    ) -> None:
        try:
            import pyaudiowpatch as pyaudio
            raw_index = int(device.id.split(":", 1)[1])
            with pyaudio.PyAudio() as p:
                info = p.get_device_info_by_index(raw_index)
                src_rate = int(info.get("defaultSampleRate", device.sample_rate))
                channels = max(1, int(info.get("maxInputChannels", device.channels)))
                frames_per_buffer = max(512, int(src_rate * 0.04))

                stream = p.open(
                    format=pyaudio.paInt16,
                    channels=channels,
                    rate=src_rate,
                    frames_per_buffer=frames_per_buffer,
                    input=True,
                    input_device_index=raw_index,
                )
                try:
                    while not self._stop_event.is_set():
                        data = stream.read(frames_per_buffer, exception_on_overflow=False)
                        pcm = convert_pcm_to_16k_mono(data, src_rate, channels, is_float32=False)
                        if pcm:
                            emit_level(pcm)
                            emit_pcm(pcm)
                finally:
                    stream.stop_stream()
                    stream.close()
        except Exception as exc:
            logger.error("WASAPI loopback stream stopped with error: %s", exc)
        finally:
            with self._lock:
                self._running = False

    def _start_sounddevice_stream(
        self,
        device: AudioDeviceInfo,
        emit_pcm: Callable[[bytes], None],
        emit_level: Callable[[bytes], None],
    ) -> None:
        import sounddevice as sd
        raw_index = int(device.id.split(":", 1)[1])
        src_rate = device.sample_rate or 48000
        channels = max(1, device.channels)

        def callback(indata, frames, time_info, status):
            if self._stop_event.is_set():
                return
            pcm = convert_pcm_to_16k_mono(
                bytes(indata), src_rate=src_rate, channels=channels, is_float32=True
            )
            if pcm:
                emit_level(pcm)
                emit_pcm(pcm)

        stream = sd.InputStream(
            device=raw_index,
            channels=channels,
            samplerate=src_rate,
            dtype="float32",
            blocksize=max(512, int(src_rate * 0.04)),
            callback=callback,
        )
        stream.start()
        self._sd_stream = stream

    def stop(self) -> None:
        with self._lock:
            self._stop_event.set()
            self._running = False
            sd_stream = self._sd_stream
            self._sd_stream = None
            thread = self._thread
            self._thread = None

        if sd_stream is not None:
            try:
                sd_stream.stop()
                sd_stream.close()
            except Exception:
                pass

        if thread is not None and thread.is_alive():
            thread.join(timeout=1.5)
