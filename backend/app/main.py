from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import io
import json
import logging
import os
from pathlib import Path
import time
from typing import Any, Optional

from fastapi import (
    Body,
    FastAPI,
    File,
    HTTPException,
    Query,
    Response,
    UploadFile,
    WebSocket,
    WebSocketDisconnect,
)
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles

from app.audio.capture import AudioCaptureManager
from app.audio.vad import EnergyVAD
from app.config import DEFAULT_DATA_DIR, SettingsStore, get_desktop_dist_dir
from app.hotkeys.manager import HotkeyManager
from app.llm.generator import LLMGenerator
from app.llm.prompts import build_messages, sanitize_for_teleprompter
from app.models import (
    AnswerAction,
    AnswerFormat,
    AnswerTriggerRequest,
    AppSettings,
    AppSettingsUpdate,
    AudioDeviceInfo,
    AudioStartRequest,
    ContextProfile,
    ContextProfileCreate,
    HotkeyRMode,
    LLMProvider,
    ManualTranscriptRequest,
    STTProvider,
    ScriptItemCreate,
    ScriptPushRequest,
    SessionEntry,
    Tone,
    new_id,
    utc_now_iso,
)
from app.storage.database import Database
from app.stt.base import STTEngine, TranscriptEvent
from app.stt.deepgram_engine import DeepgramEngine
from app.stt.whisper_engine import FasterWhisperEngine
from app.sync.hub import SyncHub
from app.sync.pairing import PairingManager
from app.webcam.bridge import WebcamBridge

logger = logging.getLogger(__name__)


class CuevoService:
    def __init__(
        self,
        data_dir: Optional[Path] = None,
        port: int = 8765,
        llm_generator: Optional[LLMGenerator] = None,
        audio_manager: Optional[AudioCaptureManager] = None,
        webcam_bridge: Optional[WebcamBridge] = None,
    ) -> None:
        base_dir = data_dir or DEFAULT_DATA_DIR
        self.db = Database(base_dir / "cuevo.db")
        self.settings_store = SettingsStore(base_dir / "settings.json")
        self.pairing = PairingManager(port=port, data_dir=base_dir)
        self.hub = SyncHub()
        self.audio = audio_manager or AudioCaptureManager()
        self.llm = llm_generator or LLMGenerator()
        self.hotkeys = HotkeyManager()
        self.webcam = webcam_bridge or WebcamBridge()

        self._stt: Optional[STTEngine] = None
        self._auto_vad_detector = EnergyVAD(silence_hangover_sec=1.35)
        self._loop: Optional[asyncio.AbstractEventLoop] = None

        self._transcript_history: list[dict[str, Any]] = []
        self._interim_transcript: Optional[dict[str, Any]] = None

        self._active_answer_id: Optional[str] = None
        self._active_question: str = ""
        self._active_answer: str = ""
        self._active_answer_format: AnswerFormat = (
            self.settings_store.get().default_answer_format
        )
        self._active_script: Optional[dict[str, str]] = None
        self._mode: str = "interview"

        self._answer_task: Optional[asyncio.Task] = None
        self._answer_lock = asyncio.Lock()
        self._auto_vad_pending = False

    async def startup(self) -> None:
        self._loop = asyncio.get_running_loop()
        self.hotkeys.start(
            loop=self._loop,
            on_generate=lambda: self.trigger_answer(AnswerAction.GENERATE),
            on_condense=lambda: self.trigger_answer(AnswerAction.CONDENSE),
            on_expand=lambda: self.trigger_answer(AnswerAction.EXPAND),
            on_r_action=self.handle_hotkey_r,
        )

    async def shutdown(self) -> None:
        self.hotkeys.stop()
        self.webcam.stop()
        await self.stop_listening()
        if self._answer_task and not self._answer_task.done():
            self._answer_task.cancel()
            try:
                await self._answer_task
            except BaseException:
                pass

    def get_status(self) -> dict[str, Any]:
        settings = self.settings_store.get()
        active_profile = self.db.get_active_profile()
        return {
            "listening": self.audio.is_running,
            "audio_backend": self.audio.backend,
            "active_device": (
                self.audio.active_device.model_dump()
                if self.audio.active_device
                else None
            ),
            "stt_provider": settings.stt_provider.value,
            "llm_provider": settings.llm_provider.value,
            "auto_vad": settings.auto_vad,
            "answer_format": self._active_answer_format.value,
            "hotkey_r_mode": settings.hotkey_r_mode.value,
            "hotkeys_available": self.hotkeys.available,
            "hotkeys_reason": self.hotkeys.reason,
            "desktop_count": self.hub.desktop_count,
            "mobile_count": self.hub.mobile_count,
            "mode": self._mode,
            "active_profile_id": active_profile.id if active_profile else None,
            "active_profile_name": active_profile.name if active_profile else None,
            "active_tone": active_profile.tone.value if active_profile else Tone.TECHNICAL.value,
            "transcript": list(self._transcript_history[-40:]),
            "interim_transcript": self._interim_transcript,
            "active_answer": (
                {
                    "id": self._active_answer_id,
                    "question": self._active_question,
                    "text": self._active_answer,
                    "teleprompter_text": sanitize_for_teleprompter(self._active_answer),
                    "format": self._active_answer_format.value,
                }
                if self._active_answer_id
                else None
            ),
            "active_script": self._active_script,
            "webcam": self.webcam.get_status(),
        }

    async def broadcast_status(self) -> None:
        await self.hub.broadcast_all({"type": "status", "data": self.get_status()})

    def _build_stt_engine(self) -> STTEngine:
        settings = self.settings_store.get()
        if settings.stt_provider == STTProvider.DEEPGRAM:
            return DeepgramEngine(api_key=settings.deepgram_api_key)
        return FasterWhisperEngine(
            model_size=settings.whisper_model,
            device_preference=settings.whisper_device,
        )

    async def start_listening(self, device_id: Optional[str] = None) -> AudioDeviceInfo:
        await self.stop_listening()
        settings = self.settings_store.get()
        chosen_device_id = device_id or settings.audio_device_id

        stt = self._build_stt_engine()
        ok, reason = stt.is_available()
        if not ok:
            raise HTTPException(status_code=400, detail=reason)

        await stt.start(self._on_stt_transcript)
        self._stt = stt

        loop = self._loop or asyncio.get_running_loop()

        def on_pcm(pcm: bytes) -> None:
            if self._stt is not None:
                asyncio.create_task(self._stt.push_audio(pcm))
            if self.settings_store.get().auto_vad:
                res = self._auto_vad_detector.process(pcm)
                if res.segment_pcm and not self._auto_vad_pending:
                    self._auto_vad_pending = True
                    asyncio.create_task(self._auto_trigger_when_ready())

        def on_level(level: float) -> None:
            asyncio.create_task(
                self.hub.broadcast_desktop({"type": "audio_level", "level": round(level, 3)})
            )

        try:
            selected = self.audio.start(
                device_id=chosen_device_id,
                on_pcm_16k=on_pcm,
                on_level=on_level,
                loop=loop,
            )
        except Exception as exc:
            await stt.stop()
            self._stt = None
            raise HTTPException(status_code=400, detail=str(exc)) from exc

        await self.broadcast_status()
        return selected

    async def stop_listening(self) -> None:
        self.audio.stop()
        if self._stt is not None:
            try:
                await self._stt.stop()
            except Exception:
                pass
            self._stt = None
        await self.hub.broadcast_desktop({"type": "audio_level", "level": 0.0})
        await self.broadcast_status()

    async def _auto_trigger_when_ready(self) -> None:
        try:
            await asyncio.sleep(0.45)
            if self._transcript_history and self.settings_store.get().auto_vad:
                await self.trigger_answer(AnswerAction.GENERATE)
        finally:
            self._auto_vad_pending = False

    async def _on_stt_transcript(self, event: TranscriptEvent) -> None:
        await self.ingest_transcript(
            event.text,
            is_final=event.is_final,
            event_id=event.id,
            timestamp=event.timestamp,
        )

    async def ingest_transcript(
        self,
        text: str,
        is_final: bool = True,
        event_id: Optional[str] = None,
        timestamp: Optional[str] = None,
    ) -> dict[str, Any]:
        clean = text.strip()
        if not clean:
            return {}
        item = {
            "id": event_id or new_id("tr"),
            "text": clean,
            "is_final": is_final,
            "timestamp": timestamp or utc_now_iso(),
        }
        if is_final:
            self._interim_transcript = None
            self._transcript_history.append(item)
            if len(self._transcript_history) > 80:
                self._transcript_history = self._transcript_history[-80:]
        else:
            self._interim_transcript = item

        await self.hub.broadcast_all({"type": "transcript", "item": item})
        return item

    async def clear_transcript(self) -> None:
        self._transcript_history.clear()
        self._interim_transcript = None
        await self.hub.broadcast_all({"type": "transcript_clear"})

    async def handle_hotkey_r(self) -> None:
        mode = self.settings_store.get().hotkey_r_mode
        if mode == HotkeyRMode.CLEAR_PROMPT:
            await self.clear_answer()
            return
        if self.audio.is_running:
            await self.stop_listening()
        else:
            try:
                await self.start_listening()
            except HTTPException as exc:
                await self.hub.broadcast_desktop(
                    {"type": "notice", "level": "warning", "message": exc.detail}
                )

    async def clear_answer(self) -> None:
        if self._answer_task and not self._answer_task.done():
            self._answer_task.cancel()
        self._active_answer_id = None
        self._active_question = ""
        self._active_answer = ""
        await self.hub.broadcast_all({"type": "answer_clear"})

    async def sync_mobile_profile(self, payload: dict[str, Any]) -> ContextProfile:
        target_role = str(payload.get("target_role") or payload.get("name") or "").strip()
        profile_name = target_role or "Phone Profile"
        personal_context = str(payload.get("personal_context") or "")
        resume_text = str(payload.get("resume_text") or "")
        jd_text = str(payload.get("jd_text") or target_role or "")
        talking_points = str(
            payload.get("extra_notes") or payload.get("talking_points") or ""
        )

        raw_tone = str(payload.get("tone") or "technical").strip()
        try:
            tone = Tone(raw_tone)
        except ValueError:
            tone = Tone.TECHNICAL

        raw_fmt = payload.get("default_answer_format")
        if raw_fmt:
            try:
                fmt = AnswerFormat(str(raw_fmt))
                self._active_answer_format = fmt
                self.settings_store.update(
                    AppSettingsUpdate(default_answer_format=fmt)
                )
            except ValueError:
                pass

        saved = self.db.upsert_profile(
            ContextProfileCreate(
                id="mobile-synced-profile",
                name=profile_name,
                personal_context=personal_context,
                resume_text=resume_text,
                jd_text=jd_text,
                talking_points=talking_points,
                tone=tone,
                is_active=True,
            )
        )
        await self.broadcast_status()
        return saved

    async def sync_mobile_settings(self, payload: dict[str, Any]) -> AppSettings:
        updates: dict[str, Any] = {}
        if payload.get("llm_provider"):
            try:
                updates["llm_provider"] = LLMProvider(str(payload["llm_provider"]))
            except ValueError:
                pass
        if payload.get("stt_provider"):
            try:
                updates["stt_provider"] = STTProvider(str(payload["stt_provider"]))
            except ValueError:
                pass
        if payload.get("default_answer_format"):
            try:
                fmt = AnswerFormat(str(payload["default_answer_format"]))
                updates["default_answer_format"] = fmt
                self._active_answer_format = fmt
            except ValueError:
                pass

        for text_key in ("gemini_model", "openai_base_url", "openai_model"):
            if text_key in payload and payload[text_key] is not None:
                val = str(payload[text_key]).strip()
                if text_key == "openai_base_url" or val:
                    updates[text_key] = val

        for secret_key in ("gemini_api_key", "openai_api_key", "deepgram_api_key"):
            raw_val = payload.get(secret_key)
            if isinstance(raw_val, str) and raw_val.strip():
                updates[secret_key] = raw_val.strip()

        saved = self.settings_store.update(AppSettingsUpdate(**updates))
        await self.broadcast_status()
        return saved

    async def trigger_answer(
        self,
        action: AnswerAction = AnswerAction.GENERATE,
        answer_format: Optional[AnswerFormat] = None,
        question_override: Optional[str] = None,
    ) -> str:
        async with self._answer_lock:
            if self._answer_task and not self._answer_task.done():
                self._answer_task.cancel()
                try:
                    await self._answer_task
                except BaseException:
                    pass

            settings = self.settings_store.get()
            fmt = answer_format or self._active_answer_format or settings.default_answer_format
            self._active_answer_format = fmt
            self._mode = "interview"

            transcript_lines = [entry["text"] for entry in self._transcript_history[-10:]]
            if self._interim_transcript and self._interim_transcript.get("text"):
                transcript_lines.append(self._interim_transcript["text"])

            question = (question_override or "").strip()
            if not question:
                if action in (AnswerAction.CONDENSE, AnswerAction.EXPAND) and self._active_question:
                    question = self._active_question
                elif transcript_lines:
                    question = transcript_lines[-1]
                else:
                    question = "Give a brief, confident overview of your relevant background for this role."

            if action in (AnswerAction.CONDENSE, AnswerAction.EXPAND) and not self._active_answer.strip():
                action = AnswerAction.GENERATE

            answer_id = new_id("ans")
            profile = self.db.get_active_profile()
            previous_answer = self._active_answer

            self._active_answer_id = answer_id
            self._active_question = question
            self._active_answer = ""

            system_prompt, user_prompt = build_messages(
                question=question,
                transcript_context=transcript_lines,
                profile=profile,
                answer_format=fmt,
                action=action,
                current_answer=previous_answer,
            )

            self._answer_task = asyncio.create_task(
                self._run_answer_stream(
                    answer_id=answer_id,
                    question=question,
                    action=action,
                    fmt=fmt,
                    tone=profile.tone if profile else Tone.TECHNICAL,
                    profile_id=profile.id if profile else None,
                    system_prompt=system_prompt,
                    user_prompt=user_prompt,
                )
            )
            return answer_id

    async def _run_answer_stream(
        self,
        answer_id: str,
        question: str,
        action: AnswerAction,
        fmt: AnswerFormat,
        tone: Tone,
        profile_id: Optional[str],
        system_prompt: str,
        user_prompt: str,
    ) -> None:
        settings = self.settings_store.get()
        await self.hub.broadcast_all(
            {
                "type": "answer_start",
                "id": answer_id,
                "question": question,
                "action": action.value,
                "format": fmt.value,
                "tone": tone.value,
            }
        )

        accumulated = []
        try:
            async for delta in self.llm.stream_answer(settings, system_prompt, user_prompt):
                accumulated.append(delta)
                full_text = "".join(accumulated)
                self._active_answer = full_text
                teleprompter_text = sanitize_for_teleprompter(full_text)
                await self.hub.broadcast_all(
                    {
                        "type": "answer_delta",
                        "id": answer_id,
                        "delta": delta,
                        "text": full_text,
                        "teleprompter_text": teleprompter_text,
                        "format": fmt.value,
                    }
                )

            final_text = "".join(accumulated).strip()
            self._active_answer = final_text
            teleprompter_final = sanitize_for_teleprompter(final_text)

            if final_text:
                entry = SessionEntry(
                    question=question,
                    answer=final_text,
                    answer_format=fmt,
                    action=action,
                    tone=tone,
                    profile_id=profile_id,
                )
                self.db.add_session_entry(entry)
                entry_dict = entry.model_dump()
            else:
                entry_dict = None

            await self.hub.broadcast_all(
                {
                    "type": "answer_done",
                    "id": answer_id,
                    "question": question,
                    "text": final_text,
                    "teleprompter_text": teleprompter_final,
                    "format": fmt.value,
                    "action": action.value,
                    "tone": tone.value,
                    "session_entry": entry_dict,
                }
            )
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.exception("Answer generation failed: %s", exc)
            await self.hub.broadcast_all(
                {
                    "type": "answer_error",
                    "id": answer_id,
                    "error": str(exc),
                }
            )

    async def push_script(self, title: str, content: str) -> dict[str, Any]:
        clean_title = title.strip() or "Studio Script"
        clean_content = content.strip()
        self._mode = "script"
        self._active_script = {
            "id": new_id("push"),
            "title": clean_title,
            "content": clean_content,
            "timestamp": utc_now_iso(),
        }
        payload = {
            "type": "script_push",
            **self._active_script,
        }
        await self.hub.broadcast_all(payload)
        return payload


def extract_text_from_upload(filename: str, raw_bytes: bytes) -> str:
    suffix = Path(filename or "").suffix.lower()
    if suffix == ".pdf":
        from pypdf import PdfReader

        reader = PdfReader(io.BytesIO(raw_bytes))
        pages = [page.extract_text() or "" for page in reader.pages]
        return "\n\n".join(p.strip() for p in pages if p.strip()).strip()
    return raw_bytes.decode("utf-8", errors="replace").strip()


def create_app(service: Optional[CuevoService] = None) -> FastAPI:
    port = int(os.getenv("CUEVO_PORT", "8765"))
    cuevo = service or CuevoService(port=port)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        await cuevo.startup()
        try:
            yield
        finally:
            await cuevo.shutdown()

    app = FastAPI(title="Cuevo API", version="1.0.0", lifespan=lifespan)
    app.state.cuevo = cuevo

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    # --- Health & Status ---

    @app.get("/api/health")
    async def health() -> dict[str, Any]:
        return {"ok": True, "service": "cuevo", "version": "1.0.0"}

    @app.get("/api/status")
    async def status() -> dict[str, Any]:
        return cuevo.get_status()

    # --- Pairing ---

    @app.get("/api/pairing")
    async def get_pairing(host: Optional[str] = Query(default=None)) -> dict[str, Any]:
        return cuevo.pairing.get_pairing_info(host_override=host)

    @app.post("/api/pairing/host")
    async def set_pairing_host(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        return cuevo.pairing.set_preferred_host(payload.get("host"))

    @app.post("/api/pairing/rotate")
    async def rotate_pairing_pin() -> dict[str, Any]:
        return cuevo.pairing.rotate_pin()

    @app.post("/api/pairing/verify")
    async def verify_pairing(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        ok, reason = cuevo.pairing.verify_credentials(
            pin=payload.get("pin"),
            token=payload.get("token"),
        )
        if not ok:
            raise HTTPException(status_code=401, detail=reason)
        return {
            "ok": True,
            "reason": reason,
            "service": "cuevo",
            "port": cuevo.pairing.port,
        }

    # --- Webcam Bridge ---

    @app.get("/api/webcam/status")
    async def get_webcam_status() -> dict[str, Any]:
        return cuevo.webcam.get_status()

    @app.post("/api/webcam/config")
    async def configure_webcam(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        if "rotation" in payload or "mirror" in payload:
            cuevo.webcam.set_transform(
                rotation=payload.get("rotation"),
                mirror=payload.get("mirror"),
            )
        if "virtual_cam_enabled" in payload:
            cuevo.webcam.set_virtual_cam_enabled(bool(payload["virtual_cam_enabled"]))
        st = cuevo.webcam.get_status()
        await cuevo.hub.broadcast_desktop({"type": "webcam_status", "data": st})
        return st

    @app.get("/api/webcam/snapshot")
    async def webcam_snapshot() -> Response:
        jpg = cuevo.webcam.get_latest_jpeg()
        if not jpg:
            raise HTTPException(status_code=404, detail="No camera frame received yet")
        return Response(
            content=jpg,
            media_type="image/jpeg",
            headers={"Cache-Control": "no-store"},
        )

    @app.get("/api/webcam/stream")
    async def webcam_mjpeg_stream() -> StreamingResponse:
        return StreamingResponse(
            cuevo.webcam.mjpeg_stream(),
            media_type="multipart/x-mixed-replace; boundary=frame",
            headers={"Cache-Control": "no-store"},
        )

    # --- Audio & Transcript ---

    @app.get("/api/audio/devices")
    async def list_audio_devices() -> dict[str, Any]:
        devices = cuevo.audio.list_devices()
        return {
            "backend": cuevo.audio.backend,
            "devices": [d.model_dump() for d in devices],
            "active_device": (
                cuevo.audio.active_device.model_dump()
                if cuevo.audio.active_device
                else None
            ),
            "listening": cuevo.audio.is_running,
        }

    @app.post("/api/audio/start")
    async def start_audio(req: AudioStartRequest) -> dict[str, Any]:
        selected = await cuevo.start_listening(device_id=req.device_id)
        return {"listening": True, "device": selected.model_dump()}

    @app.post("/api/audio/stop")
    async def stop_audio() -> dict[str, Any]:
        await cuevo.stop_listening()
        return {"listening": False}

    @app.post("/api/transcript/manual")
    async def manual_transcript(req: ManualTranscriptRequest) -> dict[str, Any]:
        item = await cuevo.ingest_transcript(req.text, is_final=req.is_final)
        return {"item": item}

    @app.post("/api/transcript/clear")
    async def clear_transcript() -> dict[str, Any]:
        await cuevo.clear_transcript()
        return {"ok": True}

    # --- Answer Generation ---

    @app.post("/api/answer/trigger")
    async def trigger_answer(req: AnswerTriggerRequest) -> dict[str, Any]:
        answer_id = await cuevo.trigger_answer(
            action=req.action,
            answer_format=req.format,
            question_override=req.question,
        )
        return {"ok": True, "answer_id": answer_id}

    @app.post("/api/answer/clear")
    async def clear_answer() -> dict[str, Any]:
        await cuevo.clear_answer()
        return {"ok": True}

    # --- Context Profiles & File Extraction ---

    @app.get("/api/context/profiles")
    async def list_profiles() -> list[dict[str, Any]]:
        return [p.model_dump() for p in cuevo.db.list_profiles()]

    @app.post("/api/context/profiles")
    async def save_profile(req: ContextProfileCreate) -> dict[str, Any]:
        saved = cuevo.db.upsert_profile(req)
        await cuevo.broadcast_status()
        return saved.model_dump()

    @app.put("/api/context/profiles/{profile_id}/activate")
    async def activate_profile(profile_id: str) -> dict[str, Any]:
        activated = cuevo.db.set_active_profile(profile_id)
        if not activated:
            raise HTTPException(status_code=404, detail="Context profile not found")
        await cuevo.broadcast_status()
        return activated.model_dump()

    @app.delete("/api/context/profiles/{profile_id}")
    async def delete_profile(profile_id: str) -> dict[str, Any]:
        deleted = cuevo.db.delete_profile(profile_id)
        if not deleted:
            raise HTTPException(status_code=404, detail="Context profile not found")
        await cuevo.broadcast_status()
        return {"ok": True}

    @app.post("/api/context/extract-file")
    async def extract_file(file: UploadFile = File(...)) -> dict[str, Any]:
        raw = await file.read()
        if len(raw) > 10 * 1024 * 1024:
            raise HTTPException(status_code=400, detail="File exceeds 10 MB limit")
        try:
            text = extract_text_from_upload(file.filename or "upload.txt", raw)
        except Exception as exc:
            raise HTTPException(
                status_code=400, detail=f"Could not extract text: {exc}"
            ) from exc
        return {"filename": file.filename, "text": text, "characters": len(text)}

    # --- Session History ---

    @app.get("/api/sessions")
    async def list_sessions(
        search: Optional[str] = Query(default=None),
        limit: int = Query(default=100, ge=1, le=500),
    ) -> list[dict[str, Any]]:
        entries = cuevo.db.list_session_entries(search=search, limit=limit)
        return [e.model_dump() for e in entries]

    @app.delete("/api/sessions/{entry_id}")
    async def delete_session_entry(entry_id: str) -> dict[str, Any]:
        if not cuevo.db.delete_session_entry(entry_id):
            raise HTTPException(status_code=404, detail="Session entry not found")
        return {"ok": True}

    @app.delete("/api/sessions")
    async def clear_sessions() -> dict[str, Any]:
        removed = cuevo.db.clear_session_entries()
        return {"ok": True, "removed": removed}

    # --- Studio Scripts ---

    @app.get("/api/scripts")
    async def list_scripts() -> list[dict[str, Any]]:
        return [s.model_dump() for s in cuevo.db.list_scripts()]

    @app.post("/api/scripts")
    async def save_script(req: ScriptItemCreate) -> dict[str, Any]:
        saved = cuevo.db.upsert_script(req)
        return saved.model_dump()

    @app.delete("/api/scripts/{script_id}")
    async def delete_script(script_id: str) -> dict[str, Any]:
        if not cuevo.db.delete_script(script_id):
            raise HTTPException(status_code=404, detail="Script not found")
        return {"ok": True}

    @app.post("/api/scripts/push")
    async def push_script(req: ScriptPushRequest) -> dict[str, Any]:
        if not req.content.strip():
            raise HTTPException(status_code=400, detail="Script content cannot be empty")
        return await cuevo.push_script(title=req.title, content=req.content)

    # --- Settings ---

    @app.get("/api/settings")
    async def get_settings() -> dict[str, Any]:
        return cuevo.settings_store.to_public().model_dump()

    @app.put("/api/settings")
    async def update_settings(patch: AppSettingsUpdate) -> dict[str, Any]:
        updated = cuevo.settings_store.update(patch)
        if patch.default_answer_format is not None:
            cuevo._active_answer_format = updated.default_answer_format
        await cuevo.broadcast_status()
        return cuevo.settings_store.to_public().model_dump()

    # --- WebSockets ---

    @app.websocket("/ws/desktop")
    async def ws_desktop(ws: WebSocket) -> None:
        await ws.accept()
        await cuevo.hub.register_desktop(ws)
        await ws.send_json({"type": "status", "data": cuevo.get_status()})
        await cuevo.hub.broadcast_all(
            {
                "type": "clients",
                "desktop_count": cuevo.hub.desktop_count,
                "mobile_count": cuevo.hub.mobile_count,
            }
        )
        try:
            while True:
                raw = await ws.receive_text()
                try:
                    msg = json.loads(raw)
                except json.JSONDecodeError:
                    continue
                msg_type = msg.get("type")
                if msg_type == "ping":
                    await ws.send_json({"type": "pong"})
                elif msg_type == "generate":
                    fmt_val = msg.get("format")
                    fmt = AnswerFormat(fmt_val) if fmt_val else None
                    await cuevo.trigger_answer(
                        AnswerAction.GENERATE,
                        answer_format=fmt,
                        question_override=msg.get("question"),
                    )
                elif msg_type == "condense":
                    fmt_val = msg.get("format")
                    fmt = AnswerFormat(fmt_val) if fmt_val else None
                    await cuevo.trigger_answer(AnswerAction.CONDENSE, answer_format=fmt)
                elif msg_type == "expand":
                    fmt_val = msg.get("format")
                    fmt = AnswerFormat(fmt_val) if fmt_val else None
                    await cuevo.trigger_answer(AnswerAction.EXPAND, answer_format=fmt)
                elif msg_type == "clear":
                    await cuevo.clear_answer()
                elif msg_type == "push_script":
                    await cuevo.push_script(
                        title=msg.get("title", "Studio Script"),
                        content=msg.get("content", ""),
                    )
        except WebSocketDisconnect:
            pass
        finally:
            await cuevo.hub.unregister_desktop(ws)
            await cuevo.hub.broadcast_all(
                {
                    "type": "clients",
                    "desktop_count": cuevo.hub.desktop_count,
                    "mobile_count": cuevo.hub.mobile_count,
                }
            )

    @app.websocket("/ws/mobile")
    async def ws_mobile(
        ws: WebSocket,
        pin: Optional[str] = Query(default=None),
        token: Optional[str] = Query(default=None),
    ) -> None:
        await ws.accept()
        issued_token = cuevo.pairing.verify_and_issue_token(pin=pin, token=token)
        if not issued_token:
            await ws.close(code=4001, reason="Invalid or expired pairing PIN")
            return

        await cuevo.hub.register_mobile(ws)

        status_data = cuevo.get_status()
        await ws.send_json(
            {
                "type": "paired",
                "device_token": issued_token,
                "host": cuevo.pairing.get_pairing_info()["host"],
                "mode": cuevo._mode,
                "listening": status_data["listening"],
                "answer_format": status_data["answer_format"],
                "active_profile_name": status_data["active_profile_name"],
                "transcript": status_data["transcript"][-20:],
                "active_answer": status_data["active_answer"],
                "active_script": status_data["active_script"],
            }
        )
        await cuevo.hub.broadcast_desktop(
            {
                "type": "clients",
                "desktop_count": cuevo.hub.desktop_count,
                "mobile_count": cuevo.hub.mobile_count,
            }
        )

        try:
            while True:
                raw = await ws.receive_text()
                try:
                    msg = json.loads(raw)
                except json.JSONDecodeError:
                    continue
                msg_type = msg.get("type")
                if msg_type == "ping":
                    await ws.send_json({"type": "pong"})
                elif msg_type == "sync_profile":
                    saved = await cuevo.sync_mobile_profile(msg)
                    await ws.send_json(
                        {
                            "type": "profile_synced",
                            "profile_id": saved.id,
                            "name": saved.name,
                        }
                    )
                elif msg_type == "sync_settings":
                    await cuevo.sync_mobile_settings(msg)
                    await ws.send_json({"type": "settings_synced"})
                elif msg_type in ("generate", "condense", "expand"):
                    fmt_val = msg.get("format")
                    fmt = None
                    if fmt_val:
                        try:
                            fmt = AnswerFormat(str(fmt_val))
                        except ValueError:
                            fmt = None
                    action = AnswerAction(msg_type)
                    await cuevo.trigger_answer(
                        action,
                        answer_format=fmt,
                        question_override=msg.get("question"),
                    )
                elif msg_type == "clear":
                    await cuevo.clear_answer()
                elif msg_type == "set_format":
                    fmt_val = msg.get("format")
                    if fmt_val:
                        try:
                            fmt = AnswerFormat(str(fmt_val))
                            cuevo._active_answer_format = fmt
                            cuevo.settings_store.update(
                                AppSettingsUpdate(default_answer_format=fmt)
                            )
                            await cuevo.broadcast_status()
                        except ValueError:
                            pass
                elif msg_type == "start_audio":
                    try:
                        await cuevo.start_listening()
                    except HTTPException as exc:
                        await ws.send_json(
                            {
                                "type": "notice",
                                "level": "warning",
                                "message": exc.detail,
                            }
                        )
                elif msg_type == "stop_audio":
                    await cuevo.stop_listening()
        except WebSocketDisconnect:
            pass
        finally:
            await cuevo.hub.unregister_mobile(ws)
            await cuevo.hub.broadcast_desktop(
                {
                    "type": "clients",
                    "desktop_count": cuevo.hub.desktop_count,
                    "mobile_count": cuevo.hub.mobile_count,
                }
            )

    @app.websocket("/ws/video")
    async def ws_video(
        ws: WebSocket,
        pin: Optional[str] = Query(default=None),
        token: Optional[str] = Query(default=None),
    ) -> None:
        await ws.accept()
        issued_token = cuevo.pairing.verify_and_issue_token(pin=pin, token=token)
        if not issued_token:
            await ws.close(code=4001, reason="Invalid or expired pairing PIN")
            return

        last_broadcast = 0.0
        was_streaming = False

        try:
            while True:
                event = await ws.receive()
                if event["type"] == "websocket.disconnect":
                    break
                if event.get("bytes"):
                    cuevo.webcam.ingest_frame(event["bytes"])
                    now = time.monotonic()
                    if not was_streaming or (now - last_broadcast) >= 2.0:
                        was_streaming = True
                        last_broadcast = now
                        await cuevo.hub.broadcast_desktop(
                            {"type": "webcam_status", "data": cuevo.webcam.get_status()}
                        )
                elif event.get("text"):
                    try:
                        msg = json.loads(event["text"])
                    except json.JSONDecodeError:
                        continue
                    msg_type = msg.get("type")
                    if msg_type == "ping":
                        await ws.send_json({"type": "pong"})
                    elif msg_type == "video_config":
                        st = cuevo.webcam.set_transform(
                            rotation=msg.get("rotation"),
                            mirror=msg.get("mirror"),
                        )
                        await cuevo.hub.broadcast_desktop(
                            {"type": "webcam_status", "data": st}
                        )
        except WebSocketDisconnect:
            pass
        finally:
            st = cuevo.webcam.mark_disconnected()
            await cuevo.hub.broadcast_desktop({"type": "webcam_status", "data": st})

    # --- Optional Built Desktop SPA Static Serving ---
    desktop_dist = get_desktop_dist_dir()
    if desktop_dist.exists():
        assets_dir = desktop_dist / "assets"
        if assets_dir.exists():
            app.mount("/assets", StaticFiles(directory=str(assets_dir)), name="assets")

        @app.get("/{full_path:path}")
        async def serve_spa(full_path: str):
            clean = full_path.lstrip("/")
            if clean.startswith("api/") or clean == "api" or clean.startswith("ws/") or clean == "ws":
                raise HTTPException(status_code=404, detail="Not found")
            target = (desktop_dist / clean).resolve()
            try:
                target.relative_to(desktop_dist.resolve())
            except ValueError as exc:
                raise HTTPException(status_code=404, detail="Not found") from exc
            if clean and target.exists() and target.is_file():
                return FileResponse(str(target))
            return FileResponse(str(desktop_dist / "index.html"))

    return app


app = create_app()
