from __future__ import annotations

import json
import os
from pathlib import Path
import sys
import threading

from dotenv import load_dotenv

from app.models import AppSettings, AppSettingsUpdate, PublicSettingsView


def is_frozen() -> bool:
    return bool(getattr(sys, "frozen", False))


def get_bundle_root() -> Path:
    if is_frozen() and hasattr(sys, "_MEIPASS"):
        return Path(getattr(sys, "_MEIPASS"))
    return Path(__file__).resolve().parent.parent.parent


def get_data_dir() -> Path:
    override = os.getenv("CUEVO_DATA_DIR", "").strip()
    if override:
        return Path(override)
    if is_frozen():
        if sys.platform == "win32":
            base = Path(os.getenv("LOCALAPPDATA") or (Path.home() / "AppData" / "Local"))
        elif sys.platform == "darwin":
            base = Path.home() / "Library" / "Application Support"
        else:
            base = Path(os.getenv("XDG_DATA_HOME") or (Path.home() / ".local" / "share"))
        return base / "Cuevo"
    return Path(__file__).resolve().parent.parent / "data"


def get_whisper_cache_dir() -> Path:
    cache_dir = get_data_dir() / "models" / "whisper"
    cache_dir.mkdir(parents=True, exist_ok=True)
    return cache_dir


def get_desktop_dist_dir() -> Path:
    if is_frozen():
        return get_bundle_root() / "desktop_dist"
    return get_bundle_root() / "desktop" / "dist"


def get_icon_path() -> Path:
    if is_frozen():
        return get_bundle_root() / "cuevo.ico"
    return get_bundle_root() / "assets" / "icons" / "cuevo.ico"


BACKEND_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = BACKEND_DIR.parent
DEFAULT_DATA_DIR = get_data_dir()
DEFAULT_SETTINGS_PATH = DEFAULT_DATA_DIR / "settings.json"
DEFAULT_DB_PATH = DEFAULT_DATA_DIR / "cuevo.db"

load_dotenv(DEFAULT_DATA_DIR / ".env")
load_dotenv(BACKEND_DIR / ".env")
load_dotenv(REPO_ROOT / ".env")


def mask_secret(value: str) -> str:
    clean = (value or "").strip()
    if not clean:
        return ""
    if len(clean) <= 8:
        return "*" * len(clean)
    return f"{clean[:4]}...{clean[-4:]}"


def _looks_masked(value: str) -> bool:
    clean = value.strip()
    return "..." in clean or (len(clean) > 0 and set(clean) == {"*"})


class SettingsStore:
    def __init__(self, settings_path: Path | None = None) -> None:
        self.settings_path = settings_path or DEFAULT_SETTINGS_PATH
        self._lock = threading.RLock()
        self._settings = self._load_initial()

    def _load_initial(self) -> AppSettings:
        data: dict = {}
        if self.settings_path.exists():
            try:
                data = json.loads(self.settings_path.read_text(encoding="utf-8"))
            except Exception:
                data = {}

        # Apply environment variable defaults only when saved file does not set them
        env_gemini = os.getenv("GEMINI_API_KEY", "").strip()
        env_openai = os.getenv("OPENAI_API_KEY", "").strip()
        env_openai_base = os.getenv("OPENAI_BASE_URL", "").strip()
        env_deepgram = os.getenv("DEEPGRAM_API_KEY", "").strip()
        env_gemini_model = os.getenv("CUEVO_GEMINI_MODEL", "").strip()

        if not data.get("gemini_api_key") and env_gemini:
            data["gemini_api_key"] = env_gemini
        if not data.get("openai_api_key") and env_openai:
            data["openai_api_key"] = env_openai
        if not data.get("openai_base_url") and env_openai_base:
            data["openai_base_url"] = env_openai_base
        if not data.get("deepgram_api_key") and env_deepgram:
            data["deepgram_api_key"] = env_deepgram
        if not data.get("gemini_model") and env_gemini_model:
            data["gemini_model"] = env_gemini_model

        return AppSettings(**data)

    def get(self) -> AppSettings:
        with self._lock:
            return self._settings.model_copy(deep=True)

    def to_public(self) -> PublicSettingsView:
        s = self.get()
        return PublicSettingsView(
            audio_device_id=s.audio_device_id,
            stt_provider=s.stt_provider,
            whisper_model=s.whisper_model,
            whisper_device=s.whisper_device,
            has_deepgram_key=bool(s.deepgram_api_key.strip()),
            deepgram_key_preview=mask_secret(s.deepgram_api_key),
            llm_provider=s.llm_provider,
            has_gemini_key=bool(s.gemini_api_key.strip()),
            gemini_key_preview=mask_secret(s.gemini_api_key),
            gemini_model=s.gemini_model,
            has_openai_key=bool(s.openai_api_key.strip()),
            openai_key_preview=mask_secret(s.openai_api_key),
            openai_base_url=s.openai_base_url,
            openai_model=s.openai_model,
            default_answer_format=s.default_answer_format,
            auto_vad=s.auto_vad,
            hotkey_r_mode=s.hotkey_r_mode,
        )

    def update(self, patch: AppSettingsUpdate) -> AppSettings:
        with self._lock:
            current = self._settings.model_dump()
            updates = patch.model_dump(exclude_unset=True)

            for key_field in ("gemini_api_key", "openai_api_key", "deepgram_api_key"):
                if key_field in updates:
                    val = updates[key_field]
                    if val is None or _looks_masked(str(val)):
                        updates.pop(key_field)
                    else:
                        updates[key_field] = str(val).strip()

            current.update({k: v for k, v in updates.items() if v is not None or k == "audio_device_id"})
            self._settings = AppSettings(**current)
            self._save()
            return self._settings.model_copy(deep=True)

    def _save(self) -> None:
        self.settings_path.parent.mkdir(parents=True, exist_ok=True)
        self.settings_path.write_text(
            json.dumps(self._settings.model_dump(mode="json"), indent=2),
            encoding="utf-8",
        )
