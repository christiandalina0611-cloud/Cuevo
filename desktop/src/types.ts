export type Tone = 'technical' | 'behavioral_star' | 'concise_executive' | 'conversational';
export type AnswerFormat = 'cue_cards' | 'natural_flow';
export type AnswerAction = 'generate' | 'condense' | 'expand';
export type STTProvider = 'faster_whisper' | 'deepgram';
export type LLMProvider = 'gemini' | 'openai_compatible';
export type HotkeyRMode = 'toggle_listen' | 'clear_prompt';

export interface AudioDeviceInfo {
  id: string;
  name: string;
  backend: string;
  is_loopback: boolean;
  is_default: boolean;
  sample_rate: number;
  channels: number;
}

export interface NetworkAdapterInfo {
  ip: string;
  name: string;
  is_virtual: boolean;
  is_default_route: boolean;
}

export interface WebcamStatus {
  streaming: boolean;
  fps: number;
  frame_count: number;
  width: number;
  height: number;
  rotation: number;
  mirror: boolean;
  virtual_cam_enabled: boolean;
  virtual_cam_active: boolean;
  virtual_cam_device: string | null;
  virtual_cam_status: string;
}

export interface TranscriptItem {
  id: string;
  text: string;
  is_final: boolean;
  timestamp: string;
}

export interface ActiveAnswer {
  id: string;
  question: string;
  text: string;
  teleprompter_text: string;
  format: AnswerFormat;
  tone?: Tone;
  action?: AnswerAction;
}

export interface ContextProfile {
  id: string;
  name: string;
  personal_context: string;
  resume_text: string;
  jd_text: string;
  talking_points: string;
  tone: Tone;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface SessionEntry {
  id: string;
  session_name: string;
  question: string;
  answer: string;
  answer_format: AnswerFormat;
  action: AnswerAction;
  tone: Tone;
  profile_id: string | null;
  created_at: string;
}

export interface ScriptItem {
  id: string;
  title: string;
  content: string;
  created_at: string;
  updated_at: string;
}

export interface PublicSettings {
  audio_device_id: string | null;
  stt_provider: STTProvider;
  whisper_model: string;
  whisper_device: string;
  has_deepgram_key: boolean;
  deepgram_key_preview: string;
  llm_provider: LLMProvider;
  has_gemini_key: boolean;
  gemini_key_preview: string;
  gemini_model: string;
  has_openai_key: boolean;
  openai_key_preview: string;
  openai_base_url: string;
  openai_model: string;
  default_answer_format: AnswerFormat;
  auto_vad: boolean;
  hotkey_r_mode: HotkeyRMode;
}

export interface PairingInfo {
  host: string;
  port: number;
  pin: string;
  expires_at: string;
  ws_url: string;
  qr_payload: string;
  adapters?: NetworkAdapterInfo[];
}

export interface ServiceStatus {
  listening: boolean;
  audio_backend: string;
  active_device: AudioDeviceInfo | null;
  stt_provider: STTProvider;
  llm_provider: LLMProvider;
  auto_vad: boolean;
  answer_format: AnswerFormat;
  hotkey_r_mode: HotkeyRMode;
  hotkeys_available: boolean;
  hotkeys_reason: string;
  desktop_count: number;
  mobile_count: number;
  mode: 'interview' | 'script';
  active_profile_id: string | null;
  active_profile_name?: string | null;
  active_tone: Tone;
  transcript: TranscriptItem[];
  interim_transcript: TranscriptItem | null;
  active_answer: ActiveAnswer | null;
  active_script: { id?: string; title: string; content: string; timestamp?: string } | null;
  webcam?: WebcamStatus;
}

export const TONE_LABELS: Record<Tone, string> = {
  technical: 'Technical',
  behavioral_star: 'Behavioral / STAR',
  concise_executive: 'Concise Executive',
  conversational: 'Conversational',
};
