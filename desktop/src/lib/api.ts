import type {
  AnswerAction,
  AnswerFormat,
  AudioDeviceInfo,
  ContextProfile,
  PairingInfo,
  PublicSettings,
  ScriptItem,
  ServiceStatus,
  SessionEntry,
  Tone,
  WebcamStatus,
} from '../types';

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    headers: {
      ...(init?.body instanceof FormData ? {} : { 'Content-Type': 'application/json' }),
      ...(init?.headers ?? {}),
    },
    ...init,
  });

  if (!res.ok) {
    let detail = `Request failed (${res.status})`;
    try {
      const errJson = await res.json();
      if (errJson?.detail) detail = String(errJson.detail);
    } catch {
      // ignore non-json error bodies
    }
    throw new Error(detail);
  }
  return (await res.json()) as T;
}

export const api = {
  getStatus: () => request<ServiceStatus>('/api/status'),
  getPairing: (host?: string) =>
    request<PairingInfo>(
      `/api/pairing${host ? `?host=${encodeURIComponent(host)}` : ''}`
    ),
  setPairingHost: (host: string) =>
    request<PairingInfo>('/api/pairing/host', {
      method: 'POST',
      body: JSON.stringify({ host }),
    }),
  rotatePin: () => request<PairingInfo>('/api/pairing/rotate', { method: 'POST' }),

  getWebcamStatus: () => request<WebcamStatus>('/api/webcam/status'),
  updateWebcamConfig: (patch: {
    virtual_cam_enabled?: boolean;
    mirror?: boolean;
    rotation?: number;
  }) =>
    request<WebcamStatus>('/api/webcam/config', {
      method: 'POST',
      body: JSON.stringify(patch),
    }),

  listAudioDevices: () =>
    request<{
      backend: string;
      devices: AudioDeviceInfo[];
      active_device: AudioDeviceInfo | null;
      listening: boolean;
    }>('/api/audio/devices'),
  startAudio: (deviceId?: string | null) =>
    request<{ listening: boolean; device: AudioDeviceInfo }>('/api/audio/start', {
      method: 'POST',
      body: JSON.stringify({ device_id: deviceId ?? null }),
    }),
  stopAudio: () =>
    request<{ listening: boolean }>('/api/audio/stop', { method: 'POST' }),

  sendManualTranscript: (text: string) =>
    request<{ item: unknown }>('/api/transcript/manual', {
      method: 'POST',
      body: JSON.stringify({ text, is_final: true }),
    }),
  clearTranscript: () => request('/api/transcript/clear', { method: 'POST' }),

  triggerAnswer: (action: AnswerAction, format?: AnswerFormat, question?: string) =>
    request<{ ok: boolean; answer_id: string }>('/api/answer/trigger', {
      method: 'POST',
      body: JSON.stringify({ action, format, question }),
    }),
  clearAnswer: () => request('/api/answer/clear', { method: 'POST' }),

  listProfiles: () => request<ContextProfile[]>('/api/context/profiles'),
  saveProfile: (payload: {
    id?: string;
    name: string;
    personal_context?: string;
    resume_text: string;
    jd_text: string;
    talking_points: string;
    tone: Tone;
    is_active: boolean;
  }) =>
    request<ContextProfile>('/api/context/profiles', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
  activateProfile: (id: string) =>
    request<ContextProfile>(`/api/context/profiles/${id}/activate`, { method: 'PUT' }),
  deleteProfile: (id: string) =>
    request(`/api/context/profiles/${id}`, { method: 'DELETE' }),
  extractFile: async (file: File) => {
    const form = new FormData();
    form.append('file', file);
    return request<{ filename: string; text: string; characters: number }>(
      '/api/context/extract-file',
      { method: 'POST', body: form }
    );
  },

  listSessions: (search = '') =>
    request<SessionEntry[]>(
      `/api/sessions${search ? `?search=${encodeURIComponent(search)}` : ''}`
    ),
  deleteSession: (id: string) =>
    request(`/api/sessions/${id}`, { method: 'DELETE' }),
  clearSessions: () => request('/api/sessions', { method: 'DELETE' }),

  listScripts: () => request<ScriptItem[]>('/api/scripts'),
  saveScript: (payload: { id?: string; title: string; content: string }) =>
    request<ScriptItem>('/api/scripts', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
  deleteScript: (id: string) =>
    request(`/api/scripts/${id}`, { method: 'DELETE' }),
  pushScript: (title: string, content: string) =>
    request('/api/scripts/push', {
      method: 'POST',
      body: JSON.stringify({ title, content }),
    }),

  getSettings: () => request<PublicSettings>('/api/settings'),
  updateSettings: (patch: Record<string, unknown>) =>
    request<PublicSettings>('/api/settings', {
      method: 'PUT',
      body: JSON.stringify(patch),
    }),
};
