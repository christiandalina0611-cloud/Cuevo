from __future__ import annotations

import io
from pathlib import Path
import time

from fastapi.testclient import TestClient
from PIL import Image
import pytest
from starlette.websockets import WebSocketDisconnect

from app.main import CuevoService, create_app
from app.webcam.bridge import WebcamBridge


def _make_jpeg_bytes(width: int = 160, height: int = 120, color=(247, 178, 139)) -> bytes:
    img = Image.new("RGB", (width, height), color)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=85)
    return buf.getvalue()


class FakeVirtualCam:
    def __init__(self, width: int, height: int, fps: int) -> None:
        self.width = width
        self.height = height
        self.fps = fps
        self.device = "Fake OBS Virtual Camera"
        self.sent_shapes: list[tuple[int, int, int]] = []
        self.closed = False

    def send(self, frame) -> None:
        self.sent_shapes.append(tuple(frame.shape))

    def close(self) -> None:
        self.closed = True


def test_webcam_bridge_processes_transforms_and_virtual_cam_output():
    created: list[FakeVirtualCam] = []

    def factory(w: int, h: int, fps: int):
        cam = FakeVirtualCam(w, h, fps)
        created.append(cam)
        return cam

    bridge = WebcamBridge(output_size=(1280, 720), target_fps=30, virtual_cam_factory=factory)
    try:
        bridge.set_transform(rotation=90, mirror=True)
        assert bridge.ingest_frame(_make_jpeg_bytes(width=160, height=120)) is True

        for _ in range(40):
            st = bridge.get_status()
            if st["virtual_cam_active"] and st["width"] == 120:
                break
            time.sleep(0.05)

        st = bridge.get_status()
        assert st["streaming"] is True
        # 160x120 rotated by 90 degrees becomes 120x160
        assert st["width"] == 120
        assert st["height"] == 160
        assert st["mirror"] is True
        assert st["virtual_cam_active"] is True
        assert created and created[0].sent_shapes[-1] == (720, 1280, 3)
        assert bridge.get_latest_jpeg() is not None
    finally:
        bridge.stop()

    assert created[0].closed is True


def test_webcam_bridge_falls_back_gracefully_without_obs_virtual_cam():
    def missing_factory(w: int, h: int, fps: int):
        raise RuntimeError("OBS Virtual Camera not found")

    bridge = WebcamBridge(virtual_cam_factory=missing_factory)
    try:
        assert bridge.ingest_frame(_make_jpeg_bytes()) is True
        for _ in range(30):
            if bridge.get_latest_jpeg() is not None and "Preview only" in bridge.get_status()["virtual_cam_status"]:
                break
            time.sleep(0.05)

        st = bridge.get_status()
        assert st["streaming"] is True
        assert st["virtual_cam_active"] is False
        assert "Preview only" in st["virtual_cam_status"]
        assert bridge.get_latest_jpeg() is not None
    finally:
        bridge.stop()


def test_ws_video_and_webcam_rest_endpoints(tmp_path: Path):
    created: list[FakeVirtualCam] = []
    bridge = WebcamBridge(virtual_cam_factory=lambda w, h, fps: created.append(FakeVirtualCam(w, h, fps)) or created[-1])
    service = CuevoService(data_dir=tmp_path, webcam_bridge=bridge)
    app = create_app(service)

    with TestClient(app) as client:
        pin = client.get("/api/pairing").json()["pin"]
        wrong = "0000" if pin != "0000" else "9999"

        with pytest.raises(WebSocketDisconnect) as exc_info:
            with client.websocket_connect(f"/ws/video?pin={wrong}") as ws:
                ws.receive_bytes()
        assert exc_info.value.code == 4001

        jpg = _make_jpeg_bytes(width=192, height=108)
        with client.websocket_connect(f"/ws/video?pin={pin}") as ws:
            ws.send_json({"type": "video_config", "rotation": 0, "mirror": False})
            ws.send_bytes(jpg)
            for _ in range(30):
                st = client.get("/api/webcam/status").json()
                if st["frame_count"] >= 1 and st["width"] == 192:
                    break
                time.sleep(0.05)

            snap = client.get("/api/webcam/snapshot")
            assert snap.status_code == 200
            assert snap.headers["content-type"] == "image/jpeg"

            cfg = client.post(
                "/api/webcam/config",
                json={"virtual_cam_enabled": False, "mirror": True},
            ).json()
            assert cfg["virtual_cam_enabled"] is False
            assert cfg["mirror"] is True

        # After closing /ws/video, streaming flips cleanly to False
        final_st = client.get("/api/webcam/status").json()
        assert final_st["streaming"] is False
