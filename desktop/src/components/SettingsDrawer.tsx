import { useEffect, useState } from 'react';
import { RefreshCw, X } from 'lucide-react';
import { api } from '../lib/api';
import type {
  AudioDeviceInfo,
  HotkeyRMode,
  LLMProvider,
  PublicSettings,
  STTProvider,
} from '../types';

interface SettingsDrawerProps {
  open: boolean;
  onClose: () => void;
  hotkeysAvailable: boolean;
  hotkeysReason: string;
  onUpdated: () => void;
  onNotify: (msg: string) => void;
}

export function SettingsDrawer({
  open,
  onClose,
  hotkeysAvailable,
  hotkeysReason,
  onUpdated,
  onNotify,
}: SettingsDrawerProps) {
  const [settings, setSettings] = useState<PublicSettings | null>(null);
  const [devices, setDevices] = useState<AudioDeviceInfo[]>([]);
  const [audioBackend, setAudioBackend] = useState('none');

  const [audioDeviceId, setAudioDeviceId] = useState<string>('');
  const [sttProvider, setSttProvider] = useState<STTProvider>('faster_whisper');
  const [whisperModel, setWhisperModel] = useState('base.en');
  const [whisperDevice, setWhisperDevice] = useState('auto');
  const [deepgramKey, setDeepgramKey] = useState('');

  const [llmProvider, setLlmProvider] = useState<LLMProvider>('gemini');
  const [geminiKey, setGeminiKey] = useState('');
  const [geminiModel, setGeminiModel] = useState('gemini-2.5-flash');
  const [openaiKey, setOpenaiKey] = useState('');
  const [openaiBaseUrl, setOpenaiBaseUrl] = useState('');
  const [openaiModel, setOpenaiModel] = useState('gpt-4o-mini');

  const [autoVad, setAutoVad] = useState(false);
  const [hotkeyRMode, setHotkeyRMode] = useState<HotkeyRMode>('toggle_listen');
  const [virtualCamEnabled, setVirtualCamEnabled] = useState(true);
  const [virtualCamStatus, setVirtualCamStatus] = useState('');
  const [webcamMirror, setWebcamMirror] = useState(false);
  const [saving, setSaving] = useState(false);

  const loadAll = async () => {
    const [s, audioInfo, webcam] = await Promise.all([
      api.getSettings(),
      api.listAudioDevices(),
      api.getWebcamStatus(),
    ]);
    setSettings(s);
    setDevices(audioInfo.devices);
    setAudioBackend(audioInfo.backend);

    setAudioDeviceId(s.audio_device_id ?? '');
    setSttProvider(s.stt_provider);
    setWhisperModel(s.whisper_model);
    setWhisperDevice(s.whisper_device);
    setDeepgramKey('');

    setLlmProvider(s.llm_provider);
    setGeminiKey('');
    setGeminiModel(s.gemini_model);
    setOpenaiKey('');
    setOpenaiBaseUrl(s.openai_base_url);
    setOpenaiModel(s.openai_model);

    setAutoVad(s.auto_vad);
    setHotkeyRMode(s.hotkey_r_mode);
    setVirtualCamEnabled(webcam.virtual_cam_enabled);
    setVirtualCamStatus(webcam.virtual_cam_status);
    setWebcamMirror(webcam.mirror);
  };

  useEffect(() => {
    if (open) {
      loadAll().catch(() => {});
    }
  }, [open]);

  if (!open) return null;

  const refreshDevices = async () => {
    const info = await api.listAudioDevices();
    setDevices(info.devices);
    setAudioBackend(info.backend);
  };

  const handleSave = async () => {
    setSaving(true);
    try {
      const payload: Record<string, unknown> = {
        audio_device_id: audioDeviceId || null,
        stt_provider: sttProvider,
        whisper_model: whisperModel,
        whisper_device: whisperDevice,
        llm_provider: llmProvider,
        gemini_model: geminiModel.trim() || 'gemini-2.5-flash',
        openai_base_url: openaiBaseUrl.trim(),
        openai_model: openaiModel.trim() || 'gpt-4o-mini',
        auto_vad: autoVad,
        hotkey_r_mode: hotkeyRMode,
      };
      if (deepgramKey.trim()) payload.deepgram_api_key = deepgramKey.trim();
      if (geminiKey.trim()) payload.gemini_api_key = geminiKey.trim();
      if (openaiKey.trim()) payload.openai_api_key = openaiKey.trim();

      await Promise.all([
        api.updateSettings(payload),
        api.updateWebcamConfig({
          virtual_cam_enabled: virtualCamEnabled,
          mirror: webcamMirror,
        }),
      ]);
      onUpdated();
      onNotify('Settings saved.');
      onClose();
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Failed to save settings');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-black/60 backdrop-blur-sm">
      <div className="flex h-full w-full max-w-xl flex-col border-l border-white/[0.08] bg-[#1E1B1E]">
        <div className="flex items-center justify-between border-b border-white/[0.08] px-6 py-4">
          <div>
            <h2 className="text-lg font-bold text-[#F7F3EE]">Cuevo Settings</h2>
            <p className="text-xs text-[#A99FA6]">
              Audio loopback device, STT engine, LLM keys, and global hotkeys.
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="flex h-9 w-9 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="flex-1 space-y-6 overflow-y-auto px-6 py-5">
          {/* Audio Loopback Picker */}
          <section className="space-y-2.5">
            <div className="flex items-center justify-between">
              <label className="text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
                System Audio Loopback ({audioBackend})
              </label>
              <button
                type="button"
                onClick={refreshDevices}
                className="flex items-center gap-1 text-[11px] font-semibold text-[#F7B28B]"
              >
                <RefreshCw className="h-3 w-3" />
                <span>Refresh</span>
              </button>
            </div>
            <select
              value={audioDeviceId}
              onChange={(e) => setAudioDeviceId(e.target.value)}
              className="cuevo-input text-xs"
            >
              <option value="">Auto-detect default loopback device</option>
              {devices.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.name} ({d.sample_rate}Hz)
                </option>
              ))}
            </select>
            <p className="text-[11px] text-[#A99FA6]">
              Windows uses WASAPI loopback via pyaudiowpatch (headphones-safe, zero mic bleed). macOS uses BlackHole via sounddevice.
            </p>
          </section>

          {/* STT Engine */}
          <section className="space-y-3 border-t border-white/[0.06] pt-4">
            <label className="block text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
              Speech-to-Text Engine
            </label>
            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setSttProvider('faster_whisper')}
                className={`rounded-full border px-3 py-2 text-xs font-bold ${
                  sttProvider === 'faster_whisper'
                    ? 'border-[#F7B28B] bg-[#F7B28B] text-[#1A1412]'
                    : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                }`}
              >
                Local faster-whisper
              </button>
              <button
                type="button"
                onClick={() => setSttProvider('deepgram')}
                className={`rounded-full border px-3 py-2 text-xs font-bold ${
                  sttProvider === 'deepgram'
                    ? 'border-[#F7B28B] bg-[#F7B28B] text-[#1A1412]'
                    : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                }`}
              >
                Cloud Deepgram WS
              </button>
            </div>

            {sttProvider === 'faster_whisper' ? (
              <div className="grid grid-cols-2 gap-2.5">
                <div>
                  <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                    Whisper Model
                  </label>
                  <input
                    type="text"
                    value={whisperModel}
                    onChange={(e) => setWhisperModel(e.target.value)}
                    className="cuevo-input text-xs"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                    Compute Device
                  </label>
                  <select
                    value={whisperDevice}
                    onChange={(e) => setWhisperDevice(e.target.value)}
                    className="cuevo-input text-xs"
                  >
                    <option value="auto">Auto (CUDA / CPU int8)</option>
                    <option value="cuda">Force CUDA</option>
                    <option value="cpu">Force CPU (int8)</option>
                  </select>
                </div>
              </div>
            ) : (
              <div>
                <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                  Deepgram API Key{' '}
                  {settings?.has_deepgram_key && `(${settings.deepgram_key_preview})`}
                </label>
                <input
                  type="password"
                  value={deepgramKey}
                  onChange={(e) => setDeepgramKey(e.target.value)}
                  placeholder="Enter new Deepgram key to update..."
                  className="cuevo-input text-xs"
                />
              </div>
            )}
          </section>

          {/* LLM Provider */}
          <section className="space-y-3 border-t border-white/[0.06] pt-4">
            <label className="block text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
              AI Answer Model
            </label>
            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setLlmProvider('gemini')}
                className={`rounded-full border px-3 py-2 text-xs font-bold ${
                  llmProvider === 'gemini'
                    ? 'border-[#F7B28B] bg-[#F7B28B] text-[#1A1412]'
                    : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                }`}
              >
                Google Gemini
              </button>
              <button
                type="button"
                onClick={() => setLlmProvider('openai_compatible')}
                className={`rounded-full border px-3 py-2 text-xs font-bold ${
                  llmProvider === 'openai_compatible'
                    ? 'border-[#F7B28B] bg-[#F7B28B] text-[#1A1412]'
                    : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                }`}
              >
                OpenAI-Compatible
              </button>
            </div>

            {llmProvider === 'gemini' ? (
              <div className="space-y-2.5">
                <div>
                  <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                    Gemini API Key{' '}
                    {settings?.has_gemini_key && `(${settings.gemini_key_preview})`}
                  </label>
                  <input
                    type="password"
                    value={geminiKey}
                    onChange={(e) => setGeminiKey(e.target.value)}
                    placeholder="Enter new Gemini API key..."
                    className="cuevo-input text-xs"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                    Gemini Model (editable Flash default)
                  </label>
                  <input
                    type="text"
                    value={geminiModel}
                    onChange={(e) => setGeminiModel(e.target.value)}
                    className="cuevo-input text-xs"
                  />
                </div>
              </div>
            ) : (
              <div className="space-y-2.5">
                <div>
                  <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                    API Key {settings?.has_openai_key && `(${settings.openai_key_preview})`}
                  </label>
                  <input
                    type="password"
                    value={openaiKey}
                    onChange={(e) => setOpenaiKey(e.target.value)}
                    placeholder="Enter new OpenAI-compatible API key..."
                    className="cuevo-input text-xs"
                  />
                </div>
                <div className="grid grid-cols-2 gap-2.5">
                  <div>
                    <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                      Base URL (optional)
                    </label>
                    <input
                      type="text"
                      value={openaiBaseUrl}
                      onChange={(e) => setOpenaiBaseUrl(e.target.value)}
                      placeholder="https://api.openai.com/v1"
                      className="cuevo-input text-xs"
                    />
                  </div>
                  <div>
                    <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                      Model Name
                    </label>
                    <input
                      type="text"
                      value={openaiModel}
                      onChange={(e) => setOpenaiModel(e.target.value)}
                      className="cuevo-input text-xs"
                    />
                  </div>
                </div>
              </div>
            )}
          </section>

          {/* Triggers & Hotkeys */}
          <section className="space-y-3 border-t border-white/[0.06] pt-4">
            <label className="block text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
              Triggers & Global Hotkeys
            </label>

            <label className="flex items-center justify-between rounded-[18px] border border-white/[0.08] bg-[#282328]/70 px-4 py-3 cursor-pointer">
              <div>
                <div className="text-xs font-bold text-[#F7F3EE]">Auto-VAD Trigger</div>
                <div className="text-[11px] text-[#A99FA6]">
                  Automatically generate when interviewer pauses speaking
                </div>
              </div>
              <input
                type="checkbox"
                checked={autoVad}
                onChange={(e) => setAutoVad(e.target.checked)}
                className="h-4 w-4 accent-[#F7B28B]"
              />
            </label>

            <div>
              <label className="mb-1 block text-[11px] font-semibold text-[#A99FA6]">
                Ctrl + Shift + R Behavior
              </label>
              <select
                value={hotkeyRMode}
                onChange={(e) => setHotkeyRMode(e.target.value as HotkeyRMode)}
                className="cuevo-input text-xs"
              >
                <option value="toggle_listen">Pause / Resume Audio Listening</option>
                <option value="clear_prompt">Clear Active Answer</option>
              </select>
            </div>

            <div className="rounded-[18px] border border-[#F7B28B]/25 bg-[#2A1E16] p-3.5 text-[11.5px] text-[#F7F3EE]">
              <div className="flex items-center gap-2 font-bold">
                <span
                  className={`h-2 w-2 rounded-full ${
                    hotkeysAvailable ? 'bg-[#A7D7C5]' : 'bg-[#F7B28B]'
                  }`}
                />
                <span>Global Hotkeys: {hotkeysReason}</span>
              </div>
              <p className="mt-1.5 text-[#A99FA6]">
                Ctrl+Shift+Space (Generate) · Ctrl+Shift+S (Condense) · Ctrl+Shift+E (Expand) · Ctrl+Shift+R (Listen/Clear)
              </p>
            </div>
          </section>

          {/* Virtual Webcam Output */}
          <section className="space-y-3 border-t border-white/[0.06] pt-4">
            <label className="block text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
              Virtual Webcam Output
            </label>

            <label className="flex items-center justify-between rounded-[18px] border border-white/[0.08] bg-[#282328]/70 px-4 py-3 cursor-pointer">
              <div>
                <div className="text-xs font-bold text-[#F7F3EE]">Output to OBS Virtual Camera</div>
                <div className="text-[11px] text-[#A99FA6]">
                  {virtualCamStatus || 'Preview only when OBS Virtual Camera is absent'}
                </div>
              </div>
              <input
                type="checkbox"
                checked={virtualCamEnabled}
                onChange={(e) => setVirtualCamEnabled(e.target.checked)}
                className="h-4 w-4 accent-[#A7D7C5]"
              />
            </label>

            <label className="flex items-center justify-between rounded-[18px] border border-white/[0.08] bg-[#282328]/70 px-4 py-3 cursor-pointer">
              <div>
                <div className="text-xs font-bold text-[#F7F3EE]">Mirror Phone Webcam</div>
                <div className="text-[11px] text-[#A99FA6]">
                  Flip incoming mobile camera frames horizontally
                </div>
              </div>
              <input
                type="checkbox"
                checked={webcamMirror}
                onChange={(e) => setWebcamMirror(e.target.checked)}
                className="h-4 w-4 accent-[#F7B28B]"
              />
            </label>
          </section>
        </div>

        <div className="flex items-center justify-end gap-2 border-t border-white/[0.08] px-6 py-4">
          <button
            type="button"
            onClick={onClose}
            className="rounded-full border border-white/[0.08] bg-[#282328] px-4 py-2 text-xs font-semibold text-[#A99FA6]"
          >
            Cancel
          </button>
          <button
            type="button"
            onClick={handleSave}
            disabled={saving}
            className="rounded-full bg-[#F7B28B] px-5 py-2 text-xs font-bold text-[#1A1412]"
          >
            {saving ? 'Saving...' : 'Save Settings'}
          </button>
        </div>
      </div>
    </div>
  );
}
