import { useEffect, useMemo, useState } from 'react';
import { FilePlus2, Save, Send, Trash2 } from 'lucide-react';
import { api } from '../lib/api';
import type { ScriptItem } from '../types';

interface StudioScriptViewProps {
  mobileCount: number;
  onNotify: (msg: string) => void;
}

export function StudioScriptView({ mobileCount, onNotify }: StudioScriptViewProps) {
  const [scripts, setScripts] = useState<ScriptItem[]>([]);
  const [selectedId, setSelectedId] = useState<string | undefined>(undefined);
  const [title, setTitle] = useState('');
  const [content, setContent] = useState('');
  const [saving, setSaving] = useState(false);

  const loadScripts = async () => {
    try {
      const list = await api.listScripts();
      setScripts(list);
    } catch {
      // ignore initial error
    }
  };

  useEffect(() => {
    loadScripts();
  }, []);

  const wordCount = useMemo(() => {
    const trimmed = content.trim();
    if (!trimmed) return 0;
    return trimmed.split(/\s+/).filter(Boolean).length;
  }, [content]);

  const readTimeLabel = useMemo(() => {
    if (wordCount === 0) return '0 sec';
    const secs = Math.ceil((wordCount / 140) * 60);
    if (secs < 60) return `~${secs} sec`;
    const m = Math.floor(secs / 60);
    const s = secs % 60;
    return s === 0 ? `~${m} min` : `~${m} min ${s} sec`;
  }, [wordCount]);

  const selectScript = (item: ScriptItem) => {
    setSelectedId(item.id);
    setTitle(item.title);
    setContent(item.content);
  };

  const resetNew = () => {
    setSelectedId(undefined);
    setTitle('');
    setContent('');
  };

  const handleSave = async () => {
    if (!content.trim()) {
      onNotify('Write or paste script content before saving.');
      return;
    }
    setSaving(true);
    try {
      const saved = await api.saveScript({
        id: selectedId,
        title: title.trim() || content.trim().split('\n')[0].slice(0, 48),
        content,
      });
      setSelectedId(saved.id);
      setTitle(saved.title);
      await loadScripts();
      onNotify(`Saved "${saved.title}"`);
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Failed to save script');
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async (id: string) => {
    try {
      await api.deleteScript(id);
      if (selectedId === id) resetNew();
      await loadScripts();
      onNotify('Deleted script');
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Failed to delete script');
    }
  };

  const handlePushToPhone = async () => {
    if (!content.trim()) {
      onNotify('Paste or write a script first before pushing to your phone.');
      return;
    }
    try {
      const scriptTitle = title.trim() || 'Studio Script';
      await api.pushScript(scriptTitle, content);
      onNotify(
        mobileCount > 0
          ? `Pushed "${scriptTitle}" to paired mobile teleprompter.`
          : `Queued "${scriptTitle}". Pair your phone to start scrolling.`
      );
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Failed to push script');
    }
  };

  return (
    <div className="mx-auto grid max-w-[1440px] grid-cols-1 gap-5 px-5 py-5 lg:grid-cols-12">
      {/* Saved Scripts Sidebar */}
      <aside className="cuevo-card flex flex-col p-4 lg:col-span-4">
        <div className="flex items-center justify-between pb-3 border-b border-white/[0.06]">
          <div>
            <h2 className="text-sm font-bold text-[#F7F3EE]">Studio Scripts</h2>
            <p className="text-xs text-[#A99FA6]">
              {scripts.length === 1 ? '1 script saved' : `${scripts.length} scripts saved`}
            </p>
          </div>
          <button
            type="button"
            onClick={resetNew}
            className="flex items-center gap-1.5 rounded-full bg-[#F7B28B] px-3 py-1.5 text-xs font-bold text-[#1A1412]"
          >
            <FilePlus2 className="h-3.5 w-3.5" />
            <span>New</span>
          </button>
        </div>

        <div className="mt-3 flex-1 space-y-2.5 overflow-y-auto max-h-[540px]">
          {scripts.length === 0 ? (
            <div className="rounded-[18px] bg-[#141214]/60 p-5 text-center">
              <p className="text-xs font-semibold text-[#F7F3EE]">No saved scripts yet</p>
              <p className="mt-1 text-[11.5px] text-[#A99FA6]">
                Paste a prepared intro, pitch, or video script on the right and push it directly to VoicePrompter on your phone.
              </p>
            </div>
          ) : (
            scripts.map((s) => (
              <div
                key={s.id}
                onClick={() => selectScript(s)}
                className={`cursor-pointer rounded-[18px] border p-3.5 transition-colors ${
                  selectedId === s.id
                    ? 'border-[#F7B28B]/45 bg-[#282328]'
                    : 'border-white/[0.06] bg-[#141214]/60 hover:border-white/[0.14]'
                }`}
              >
                <div className="flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2 min-w-0">
                    <span className="h-2 w-2 shrink-0 rounded-full bg-[#F7B28B]" />
                    <span className="truncate text-sm font-bold text-[#F7F3EE]">
                      {s.title}
                    </span>
                  </div>
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      handleDelete(s.id);
                    }}
                    className="rounded-full p-1 text-[#A99FA6] hover:text-[#F26B6B]"
                  >
                    <Trash2 className="h-3.5 w-3.5" />
                  </button>
                </div>
                <p className="mt-1.5 line-clamp-2 text-xs text-[#A99FA6]">
                  {s.content}
                </p>
              </div>
            ))
          )}
        </div>
      </aside>

      {/* Script Editor */}
      <section className="cuevo-card flex min-h-[580px] flex-col p-5 lg:col-span-8">
        <div className="flex flex-wrap items-center justify-between gap-2 pb-3 border-b border-white/[0.06]">
          <div className="flex items-center gap-2 text-xs font-semibold text-[#A99FA6]">
            <span className="h-2 w-2 rounded-full bg-[#A7D7C5]" />
            <span>{wordCount} words</span>
            <span>·</span>
            <span>{readTimeLabel}</span>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={handleSave}
              disabled={saving}
              className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-4 py-2 text-xs font-semibold text-[#F7F3EE] hover:border-[#F7B28B]/40"
            >
              <Save className="h-3.5 w-3.5 text-[#F7B28B]" />
              <span>{saving ? 'Saving...' : 'Save Script'}</span>
            </button>

            <button
              type="button"
              onClick={handlePushToPhone}
              className="flex items-center gap-1.5 rounded-full bg-[#F7B28B] px-5 py-2 text-xs font-bold text-[#1A1412] transition-opacity hover:opacity-90"
            >
              <Send className="h-3.5 w-3.5" />
              <span>Push to Phone</span>
            </button>
          </div>
        </div>

        <input
          type="text"
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          placeholder="Title your script..."
          className="mt-4 bg-transparent text-2xl font-bold tracking-[-0.02em] text-[#F7F3EE] placeholder:text-[#A99FA6]/40 focus:outline-none"
        />

        <div className="my-3 h-px bg-white/[0.06]" />

        <textarea
          value={content}
          onChange={(e) => setContent(e.target.value)}
          placeholder="Paste your prepared talk track, presentation script, or closing statement here...&#10;&#10;Click 'Push to Phone' to load it directly into your mobile VoiceScrollEngine teleprompter."
          className="flex-1 resize-none bg-transparent text-[16px] leading-[1.7] text-[#F7F3EE] placeholder:text-[#A99FA6]/40 focus:outline-none"
        />
      </section>
    </div>
  );
}
