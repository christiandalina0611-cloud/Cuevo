from __future__ import annotations

import asyncio
from collections import deque
import io
import logging
import threading
import time
from typing import Any, AsyncIterator, Callable, Optional

import numpy as np
from PIL import Image, ImageOps

logger = logging.getLogger(__name__)


def _default_virtual_cam_factory(width: int, height: int, fps: int):
    import pyvirtualcam

    return pyvirtualcam.Camera(
        width=width,
        height=height,
        fps=fps,
        fmt=pyvirtualcam.PixelFormat.RGB,
    )


class WebcamBridge:
    """Receives phone camera JPEG frames, transforms/previews them, and feeds pyvirtualcam."""

    def __init__(
        self,
        output_size: tuple[int, int] = (1280, 720),
        target_fps: int = 30,
        virtual_cam_factory: Optional[Callable[[int, int, int], Any]] = None,
    ) -> None:
        self._output_width, self._output_height = output_size
        self._target_fps = target_fps
        self._virtual_cam_factory = virtual_cam_factory or _default_virtual_cam_factory

        self._lock = threading.Lock()
        self._cond = threading.Condition(self._lock)
        self._frame_seq = 0
        self._pending_jpeg: Optional[bytes] = None
        self._latest_preview_jpeg: Optional[bytes] = None

        self._rotation: int = 0
        self._mirror: bool = False
        self._width: int = 0
        self._height: int = 0
        self._frame_count: int = 0
        self._last_frame_at: float = 0.0
        self._recent_timestamps: deque[float] = deque()

        self._virtual_cam_enabled: bool = True
        self._virtual_cam_active: bool = False
        self._virtual_cam_device: Optional[str] = None
        self._virtual_cam_status: str = (
            "Standby — stream phone video to initialize virtual camera"
        )
        self._virtual_cam: Any = None
        self._next_vcam_retry_at: float = 0.0

        self._stopping = False
        self._worker = threading.Thread(
            target=self._worker_loop, daemon=True, name="cuevo-webcam-worker"
        )
        self._worker.start()

    def set_transform(
        self,
        rotation: Optional[int] = None,
        mirror: Optional[bool] = None,
    ) -> dict[str, Any]:
        with self._cond:
            if rotation is not None:
                norm = int(rotation) % 360
                self._rotation = norm if norm in (0, 90, 180, 270) else 0
            if mirror is not None:
                self._mirror = bool(mirror)
        return self.get_status()

    def set_virtual_cam_enabled(self, enabled: bool) -> dict[str, Any]:
        with self._cond:
            self._virtual_cam_enabled = bool(enabled)
            if not self._virtual_cam_enabled:
                self._close_virtual_cam_locked()
                self._virtual_cam_status = "Virtual camera output paused (Preview only)"
            else:
                self._next_vcam_retry_at = 0.0
                if not self._virtual_cam_active:
                    self._virtual_cam_status = (
                        "Standby — waiting for video frames to start virtual camera"
                    )
        return self.get_status()

    def mark_disconnected(self) -> dict[str, Any]:
        with self._cond:
            self._last_frame_at = 0.0
            self._recent_timestamps.clear()
            self._cond.notify_all()
        return self.get_status()

    def ingest_frame(self, jpeg_bytes: bytes) -> bool:
        if not jpeg_bytes or len(jpeg_bytes) < 12:
            return False

        now = time.monotonic()
        with self._cond:
            self._pending_jpeg = jpeg_bytes
            self._last_frame_at = now
            self._frame_count += 1
            self._recent_timestamps.append(now)
            cutoff = now - 1.5
            while self._recent_timestamps and self._recent_timestamps[0] < cutoff:
                self._recent_timestamps.popleft()
            self._cond.notify_all()
        return True

    def _compute_fps_locked(self, now: float) -> float:
        cutoff = now - 1.5
        while self._recent_timestamps and self._recent_timestamps[0] < cutoff:
            self._recent_timestamps.popleft()
        if len(self._recent_timestamps) < 2:
            return float(len(self._recent_timestamps)) if self._last_frame_at and (now - self._last_frame_at) <= 2.5 else 0.0
        span = max(0.25, self._recent_timestamps[-1] - self._recent_timestamps[0])
        return round((len(self._recent_timestamps) - 1) / span, 1)

    def get_status(self) -> dict[str, Any]:
        with self._cond:
            now = time.monotonic()
            streaming = bool(
                self._last_frame_at > 0 and (now - self._last_frame_at) <= 2.5
            )
            fps = self._compute_fps_locked(now) if streaming else 0.0
            return {
                "streaming": streaming,
                "fps": fps,
                "frame_count": self._frame_count,
                "width": self._width,
                "height": self._height,
                "rotation": self._rotation,
                "mirror": self._mirror,
                "virtual_cam_enabled": self._virtual_cam_enabled,
                "virtual_cam_active": self._virtual_cam_active,
                "virtual_cam_device": self._virtual_cam_device,
                "virtual_cam_status": self._virtual_cam_status,
            }

    def get_latest_jpeg(self) -> Optional[bytes]:
        with self._cond:
            return self._latest_preview_jpeg or self._pending_jpeg

    def wait_next_frame(self, last_seq: int, timeout: float = 1.0) -> tuple[int, Optional[bytes]]:
        with self._cond:
            if self._frame_seq <= last_seq and not self._stopping:
                self._cond.wait(timeout=timeout)
            return self._frame_seq, self._latest_preview_jpeg

    async def mjpeg_stream(self) -> AsyncIterator[bytes]:
        last_seq = 0
        while not self._stopping:
            seq, jpg = await asyncio.to_thread(self.wait_next_frame, last_seq, 1.0)
            if self._stopping:
                break
            if jpg and seq > last_seq:
                last_seq = seq
                header = (
                    b"--frame\r\n"
                    b"Content-Type: image/jpeg\r\n"
                    + f"Content-Length: {len(jpg)}\r\n\r\n".encode("ascii")
                )
                yield header + jpg + b"\r\n"
            else:
                await asyncio.sleep(0.05)

    def _close_virtual_cam_locked(self) -> None:
        cam = self._virtual_cam
        self._virtual_cam = None
        self._virtual_cam_active = False
        self._virtual_cam_device = None
        if cam is not None:
            try:
                cam.close()
            except Exception:
                pass

    def _ensure_virtual_cam_locked(self) -> Any:
        if not self._virtual_cam_enabled:
            return None
        if self._virtual_cam is not None:
            return self._virtual_cam
        now = time.monotonic()
        if now < self._next_vcam_retry_at:
            return None
        try:
            cam = self._virtual_cam_factory(
                self._output_width, self._output_height, self._target_fps
            )
            self._virtual_cam = cam
            self._virtual_cam_active = True
            self._virtual_cam_device = getattr(cam, "device", None) or "OBS Virtual Camera"
            self._virtual_cam_status = f"Active: {self._virtual_cam_device}"
            return cam
        except Exception as exc:
            self._virtual_cam = None
            self._virtual_cam_active = False
            self._virtual_cam_device = None
            msg = str(exc).lower()
            if "no module" in msg or "pyvirtualcam" in msg:
                self._virtual_cam_status = (
                    "Preview only — pyvirtualcam is unavailable in this environment"
                )
            else:
                self._virtual_cam_status = (
                    "Preview only — install OBS Studio (Virtual Camera) to use in Zoom/Meet/Teams"
                )
            self._next_vcam_retry_at = now + 8.0
            return None

    def _worker_loop(self) -> None:
        while True:
            with self._cond:
                while self._pending_jpeg is None and not self._stopping:
                    self._cond.wait(timeout=0.5)
                if self._stopping:
                    self._close_virtual_cam_locked()
                    return
                raw_jpeg = self._pending_jpeg
                self._pending_jpeg = None
                rotation = self._rotation
                mirror = self._mirror
                vcam_enabled = self._virtual_cam_enabled

            if raw_jpeg is None:
                continue

            try:
                img = Image.open(io.BytesIO(raw_jpeg)).convert("RGB")
                needs_reencode = False
                if rotation in (90, 180, 270):
                    img = img.rotate(-rotation, expand=True)
                    needs_reencode = True
                if mirror:
                    img = ImageOps.mirror(img)
                    needs_reencode = True

                width, height = img.size

                if needs_reencode:
                    buf = io.BytesIO()
                    img.save(buf, format="JPEG", quality=82)
                    preview_jpeg = buf.getvalue()
                else:
                    preview_jpeg = raw_jpeg

                with self._cond:
                    self._width = width
                    self._height = height
                    self._latest_preview_jpeg = preview_jpeg
                    self._frame_seq += 1
                    self._cond.notify_all()
                    cam = self._ensure_virtual_cam_locked() if vcam_enabled else None

                if cam is not None:
                    try:
                        padded = ImageOps.pad(
                            img,
                            (self._output_width, self._output_height),
                            color=(0, 0, 0),
                        )
                        frame_rgb = np.asarray(padded, dtype=np.uint8)
                        cam.send(frame_rgb)
                    except Exception as exc:
                        logger.warning("Virtual camera send error: %s", exc)
                        with self._cond:
                            self._close_virtual_cam_locked()
                            self._virtual_cam_status = (
                                "Preview only — virtual camera output interrupted"
                            )
                            self._next_vcam_retry_at = time.monotonic() + 5.0
            except Exception as exc:
                logger.debug("Webcam frame decode skipped: %s", exc)

    def stop(self) -> None:
        with self._cond:
            self._stopping = True
            self._cond.notify_all()
        if self._worker.is_alive():
            self._worker.join(timeout=1.5)
        with self._cond:
            self._close_virtual_cam_locked()
