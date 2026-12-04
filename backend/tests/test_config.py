from __future__ import annotations

import importlib
from pathlib import Path

from fastapi.testclient import TestClient

import app.config as cfg
from app.main import CuevoService, create_app


def test_frozen_paths_use_localappdata(monkeypatch, tmp_path: Path):
    local_app = tmp_path / "LocalAppData"
    bundle_dir = tmp_path / "Bundle"
    bundle_dir.mkdir(parents=True)

    monkeypatch.setenv("LOCALAPPDATA", str(local_app))
    monkeypatch.delenv("CUEVO_DATA_DIR", raising=False)
    monkeypatch.setattr(cfg.sys, "frozen", True, raising=False)
    monkeypatch.setattr(cfg.sys, "_MEIPASS", str(bundle_dir), raising=False)
    monkeypatch.setattr(cfg.sys, "platform", "win32", raising=False)

    data_dir = cfg.get_data_dir()
    assert data_dir == local_app / "Cuevo"
    assert cfg.get_whisper_cache_dir() == local_app / "Cuevo" / "models" / "whisper"
    assert cfg.get_desktop_dist_dir() == bundle_dir / "desktop_dist"
    assert cfg.get_icon_path() == bundle_dir / "cuevo.ico"


def test_spa_serving_and_api_404_guard(monkeypatch, tmp_path: Path):
    dist_dir = tmp_path / "desktop_dist"
    assets_dir = dist_dir / "assets"
    assets_dir.mkdir(parents=True)
    (dist_dir / "index.html").write_text("<html><body>Cuevo SPA</body></html>", encoding="utf-8")
    (assets_dir / "app.js").write_text("console.log('ok');", encoding="utf-8")

    import app.main as main_mod

    monkeypatch.setattr(main_mod, "get_desktop_dist_dir", lambda: dist_dir)
    service = CuevoService(data_dir=tmp_path / "data")
    test_app = create_app(service)

    with TestClient(test_app) as client:
        root = client.get("/")
        assert root.status_code == 200
        assert "Cuevo SPA" in root.text

        asset = client.get("/assets/app.js")
        assert asset.status_code == 200
        assert "console.log('ok')" in asset.text

        missing_api = client.get("/api/does-not-exist")
        assert missing_api.status_code == 404
