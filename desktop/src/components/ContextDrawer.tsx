import { useEffect, useState } from 'react';
import { Check, Plus, Trash2, Upload, X } from 'lucide-react';
import { api } from '../lib/api';
import { TONE_LABELS, type ContextProfile, type Tone } from '../types';

interface ContextDrawerProps {
  open: boolean;
  onClose: () => void;
  onUpdated: () => void;
  onNotify: (msg: string) => void;
}

const TONES: Tone[] = ['technical', 'behavioral_star', 'concise_executive', 'conversational'];

export function ContextDrawer({ open, onClose, onUpdated, onNotify }: ContextDrawerProps) {
  const [profiles, setProfiles] = useState<ContextProfile[]>([]);
  const [editingId, setEditingId] = useState<string | undefined>(undefined);
  const [name, setName] = useState('Default Interview Profile');
  const [tone, setTone] = useState<Tone>('technical');
  const [personalContext, setPersonalContext] = useState('');
  const [resumeText, setResumeText] = useState('');
  const [jdText, setJdText] = useState('');
  const [talkingPoints, setTalkingPoints] = useState('');
  const [saving, setSaving] = useState(false);

  const loadProfiles = async () => {
    const list = await api.listProfiles();
    setProfiles(list);
    const active = list.find((p) => p.is_active) ?? list[0];
    if (active) {
      applyToForm(active);
    }
  };

  const applyToForm = (p: ContextProfile) => {
    setEditingId(p.id);
    setName(p.name);
    setTone(p.tone);
    setPersonalContext(p.personal_context ?? '');
    setResumeText(p.resume_text);
    setJdText(p.jd_text);
    setTalkingPoints(p.talking_points);
  };

  useEffect(() => {
    if (open) {
      loadProfiles().catch(() => {});
    }
  }, [open]);

  if (!open) return null;

  const handleFileUpload = async (
    file: File | undefined,
    target: 'resume' | 'jd'
  ) => {
    if (!file) return;
    try {
      const res = await api.extractFile(file);
      if (target === 'resume') setResumeText(res.text);
      else setJdText(res.text);
      onNotify(`Loaded ${res.filename} (${res.characters} chars)`);
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'File upload failed');
    }
  };

  const handleSave = async () => {
    setSaving(true);
    try {
      await api.saveProfile({
        id: editingId,
        name: name.trim() || 'Interview Profile',
        personal_context: personalContext,
        resume_text: resumeText,
        jd_text: jdText,
        talking_points: talkingPoints,
        tone,
        is_active: true,
      });
      await loadProfiles();
      onUpdated();
      onNotify('Interview context & tone saved.');
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Could not save context');
    } finally {
      setSaving(false);
    }
  };

  const handleCreateNew = () => {
    setEditingId(undefined);
    setName('New Role Profile');
    setTone('technical');
    setPersonalContext('');
    setResumeText('');
    setJdText('');
    setTalkingPoints('');
  };

  const handleActivate = async (id: string) => {
    const p = await api.activateProfile(id);
    applyToForm(p);
    await loadProfiles();
    onUpdated();
  };

  const handleDelete = async (id: string) => {
    await api.deleteProfile(id);
    await loadProfiles();
    onUpdated();
  };

  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-black/60 backdrop-blur-sm">
      <div className="flex h-full w-full max-w-xl flex-col border-l border-white/[0.08] bg-[#1E1B1E]">
        <div className="flex items-center justify-between border-b border-white/[0.08] px-6 py-4">
          <div>
            <h2 className="text-lg font-bold text-[#F7F3EE]">Resume, JD & Tone</h2>
            <p className="text-xs text-[#A99FA6]">
              Grounds every Cuevo answer in your real background. Stored locally only.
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

        <div className="flex-1 space-y-5 overflow-y-auto px-6 py-5">
          {/* Saved Profile Chips */}
          <div>
            <div className="mb-2 flex items-center justify-between">
              <span className="text-xs font-bold uppercase tracking-wider text-[#A99FA6]">
                Profiles
              </span>
              <button
                type="button"
                onClick={handleCreateNew}
                className="flex items-center gap-1 rounded-full border border-white/[0.08] bg-[#282328] px-2.5 py-1 text-[11px] font-semibold text-[#F7B28B]"
              >
                <Plus className="h-3 w-3" />
                <span>New Profile</span>
              </button>
            </div>
            <div className="flex flex-wrap gap-2">
              {profiles.map((p) => (
                <div
                  key={p.id}
                  onClick={() => handleActivate(p.id)}
                  className={`flex cursor-pointer items-center gap-2 rounded-full border px-3 py-1.5 text-xs font-semibold transition-colors ${
                    p.is_active
                      ? 'border-[#F7B28B]/50 bg-[#F7B28B]/15 text-[#F7F3EE]'
                      : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                  }`}
                >
                  {p.is_active && <Check className="h-3 w-3 text-[#F7B28B]" />}
                  <span>{p.name}</span>
                  {profiles.length > 1 && (
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        handleDelete(p.id);
                      }}
                      className="text-[#A99FA6] hover:text-[#F26B6B]"
                    >
                      <Trash2 className="h-3 w-3" />
                    </button>
                  )}
                </div>
              ))}
            </div>
          </div>

          <div>
            <label className="mb-1.5 block text-xs font-bold text-[#F7F3EE]">
              Profile Name
            </label>
            <input
              type="text"
              value={name}
              onChange={(e) => setName(e.target.value)}
              className="cuevo-input"
              placeholder="e.g., Senior Backend @ Stripe"
            />
          </div>

          {/* Tone Selector */}
          <div>
            <label className="mb-2 block text-xs font-bold text-[#F7F3EE]">
              Answer Tone
            </label>
            <div className="grid grid-cols-2 gap-2">
              {TONES.map((t) => (
                <button
                  key={t}
                  type="button"
                  onClick={() => setTone(t)}
                  className={`rounded-full border px-3.5 py-2 text-xs font-bold transition-colors ${
                    tone === t
                      ? 'border-[#F7B28B] bg-[#F7B28B] text-[#1A1412]'
                      : 'border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]'
                  }`}
                >
                  {TONE_LABELS[t]}
                </button>
              ))}
            </div>
          </div>

          <div>
            <label className="mb-1.5 block text-xs font-bold text-[#F7F3EE]">
              Personal / Background Context
            </label>
            <textarea
              rows={3}
              value={personalContext}
              onChange={(e) => setPersonalContext(e.target.value)}
              className="cuevo-input resize-y text-xs leading-relaxed"
              placeholder="Your seniority, core specialties, industries, and communication preferences..."
            />
          </div>

          {/* Resume */}
          <div>
            <div className="mb-1.5 flex items-center justify-between">
              <label className="text-xs font-bold text-[#F7F3EE]">
                Resume / Background
              </label>
              <label className="flex cursor-pointer items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3 py-1 text-[11px] font-semibold text-[#F7B28B] hover:border-[#F7B28B]/40">
                <Upload className="h-3 w-3" />
                <span>Upload .pdf / .md / .txt</span>
                <input
                  type="file"
                  accept=".pdf,.md,.txt"
                  className="hidden"
                  onChange={(e) => handleFileUpload(e.target.files?.[0], 'resume')}
                />
              </label>
            </div>
            <textarea
              rows={5}
              value={resumeText}
              onChange={(e) => setResumeText(e.target.value)}
              className="cuevo-input resize-y text-xs leading-relaxed"
              placeholder="Paste your resume text or upload a file..."
            />
          </div>

          {/* Job Description */}
          <div>
            <div className="mb-1.5 flex items-center justify-between">
              <label className="text-xs font-bold text-[#F7F3EE]">
                Job Description
              </label>
              <label className="flex cursor-pointer items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3 py-1 text-[11px] font-semibold text-[#F7B28B] hover:border-[#F7B28B]/40">
                <Upload className="h-3 w-3" />
                <span>Upload .pdf / .md / .txt</span>
                <input
                  type="file"
                  accept=".pdf,.md,.txt"
                  className="hidden"
                  onChange={(e) => handleFileUpload(e.target.files?.[0], 'jd')}
                />
              </label>
            </div>
            <textarea
              rows={4}
              value={jdText}
              onChange={(e) => setJdText(e.target.value)}
              className="cuevo-input resize-y text-xs leading-relaxed"
              placeholder="Paste role responsibilities and requirements..."
            />
          </div>

          {/* Talking Points */}
          <div>
            <label className="mb-1.5 block text-xs font-bold text-[#F7F3EE]">
              Key Talking Points & Stories
            </label>
            <textarea
              rows={3}
              value={talkingPoints}
              onChange={(e) => setTalkingPoints(e.target.value)}
              className="cuevo-input resize-y text-xs leading-relaxed"
              placeholder="Specific metrics, wins, or questions you want to weave in..."
            />
          </div>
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
            {saving ? 'Saving...' : 'Save Context Profile'}
          </button>
        </div>
      </div>
    </div>
  );
}
