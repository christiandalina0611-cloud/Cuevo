from __future__ import annotations

from datetime import datetime, timezone
from enum import Enum
from typing import Optional
import uuid

from pydantic import BaseModel, Field


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def new_id(prefix: str = "") -> str:
    uid = uuid.uuid4().hex[:12]
    return f"{prefix}-{uid}" if prefix else uid


class Tone(str, Enum):
    TECHNICAL = "technical"
    BEHAVIORAL_STAR = "behavioral_star"
    CONCISE_EXECUTIVE = "concise_executive"
    CONVERSATIONAL = "conversational"


class AnswerFormat(str, Enum):
    CUE_CARDS = "cue_cards"
    NATURAL_FLOW = "natural_flow"


class AnswerAction(str, Enum):
    GENERATE = "generate"
    CONDENSE = "condense"
    EXPAND = "expand"


class STTProvider(str, Enum):
    FASTER_WHISPER = "faster_whisper"
    DEEPGRAM = "deepgram"


class LLMProvider(str, Enum):
    GEMINI = "gemini"
    OPENAI_COMPATIBLE = "openai_compatible"


class HotkeyRMode(str, Enum):
    TOGGLE_LISTEN = "toggle_listen"
    CLEAR_PROMPT = "clear_prompt"


class AudioDeviceInfo(BaseModel):
    id: str
    name: str
    backend: str
    is_loopback: bool = False
    is_default: bool = False
    sample_rate: int = 48000
    channels: int = 2


class ContextProfile(BaseModel):
    id: str = Field(default_factory=lambda: new_id("profile"))
    name: str = "Default Interview Profile"
    personal_context: str = ""
    resume_text: str = ""
    jd_text: str = ""
    talking_points: str = ""
    tone: Tone = Tone.TECHNICAL
    is_active: bool = False
    created_at: str = Field(default_factory=utc_now_iso)
    updated_at: str = Field(default_factory=utc_now_iso)


class ContextProfileCreate(BaseModel):
    id: Optional[str] = None
    name: str = "Untitled Profile"
    personal_context: str = ""
    resume_text: str = ""
    jd_text: str = ""
    talking_points: str = ""
    tone: Tone = Tone.TECHNICAL
    is_active: bool = True


class SessionEntry(BaseModel):
    id: str = Field(default_factory=lambda: new_id("qa"))
    session_name: str = "Interview Session"
    question: str
    answer: str
    answer_format: AnswerFormat = AnswerFormat.CUE_CARDS
    action: AnswerAction = AnswerAction.GENERATE
    tone: Tone = Tone.TECHNICAL
    profile_id: Optional[str] = None
    created_at: str = Field(default_factory=utc_now_iso)


class ScriptItem(BaseModel):
    id: str = Field(default_factory=lambda: new_id("script"))
    title: str
    content: str
    created_at: str = Field(default_factory=utc_now_iso)
    updated_at: str = Field(default_factory=utc_now_iso)


class ScriptItemCreate(BaseModel):
    id: Optional[str] = None
    title: str = "Untitled Script"
    content: str = ""


class ScriptPushRequest(BaseModel):
    title: str = "Studio Script"
    content: str


class AnswerTriggerRequest(BaseModel):
    action: AnswerAction = AnswerAction.GENERATE
    format: Optional[AnswerFormat] = None
    question: Optional[str] = None


class ManualTranscriptRequest(BaseModel):
    text: str
    is_final: bool = True


class AudioStartRequest(BaseModel):
    device_id: Optional[str] = None


class AppSettings(BaseModel):
    audio_device_id: Optional[str] = None
    stt_provider: STTProvider = STTProvider.FASTER_WHISPER
    whisper_model: str = "base.en"
    whisper_device: str = "auto"
    deepgram_api_key: str = ""
    llm_provider: LLMProvider = LLMProvider.GEMINI
    gemini_api_key: str = ""
    gemini_model: str = "gemini-2.5-flash"
    openai_api_key: str = ""
    openai_base_url: str = ""
    openai_model: str = "gpt-4o-mini"
    default_answer_format: AnswerFormat = AnswerFormat.CUE_CARDS
    auto_vad: bool = False
    hotkey_r_mode: HotkeyRMode = HotkeyRMode.TOGGLE_LISTEN


class AppSettingsUpdate(BaseModel):
    audio_device_id: Optional[str] = None
    stt_provider: Optional[STTProvider] = None
    whisper_model: Optional[str] = None
    whisper_device: Optional[str] = None
    deepgram_api_key: Optional[str] = None
    llm_provider: Optional[LLMProvider] = None
    gemini_api_key: Optional[str] = None
    gemini_model: Optional[str] = None
    openai_api_key: Optional[str] = None
    openai_base_url: Optional[str] = None
    openai_model: Optional[str] = None
    default_answer_format: Optional[AnswerFormat] = None
    auto_vad: Optional[bool] = None
    hotkey_r_mode: Optional[HotkeyRMode] = None


class PublicSettingsView(BaseModel):
    audio_device_id: Optional[str] = None
    stt_provider: STTProvider
    whisper_model: str
    whisper_device: str
    has_deepgram_key: bool
    deepgram_key_preview: str
    llm_provider: LLMProvider
    has_gemini_key: bool
    gemini_key_preview: str
    gemini_model: str
    has_openai_key: bool
    openai_key_preview: str
    openai_base_url: str
    openai_model: str
    default_answer_format: AnswerFormat
    auto_vad: bool
    hotkey_r_mode: HotkeyRMode
