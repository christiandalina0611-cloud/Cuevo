import { useEffect, useState } from 'react';
import { Copy, Search, Send, Trash2 } from 'lucide-react';
import { api } from '../lib/api';
import { TONE_LABELS, type SessionEntry } from '../types';

interface SessionHistoryViewProps {
  refreshSignal: number;
  onNotify: (msg: string) => void;
}

export function SessionHistoryView({ refreshSignal, onNotify }: SessionHistoryViewProps) {
  const [entries, setEntries] = useState<SessionEntry[]>([]);
  const [search, setSearch] = useState('');
  const [loading, setLoading] = useState(true);

  const load = async (q = search) => {
    setLoading(true);
    try {
      const data = await api.listSessions(q);
      setEntries(data);
    } catch {
      // ignore
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    load(search);
  }, [refreshSignal]);

  const handleSearchSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    load(search);
  };

  const handleCopy = async (text: string) => {
    await navigator.clipboard.writeText(text);
    onNotify('Copied answer to clipboard.');
  };

  const handleRepush = async (entry: SessionEntry) => {
    try {
      await api.pushScript(entry.question.slice(0, 60), entry.answer);
      onNotify('Pushed saved answer to mobile teleprompter.');
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Failed to push answer');
    }
  };

  const handleDelete = async (id: string) => {
    await api.deleteSession(id);
    await load(search);
  };

  const handleClearAll = async () => {
    await api.clearSessions();
    setEntries([]);
    onNotify('Cleared session history.');
  };

  return (
    <div className="mx-auto max-w-[1160px] px-5 py-5">
      <div className="cuevo-card p-5">
        <div className="flex flex-wrap items-center justify-between gap-3 pb-4 border-b border-white/[0.06]">
          <div>
            <h2 className="text-base font-bold text-[#F7F3EE]">Session Q&A History</h2>
            <p className="text-xs text-[#A99FA6]">
              Automatically logged locally in SQLite for post-interview review.
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            <form onSubmit={handleSearchSubmit} className="relative">
              <Search className="absolute left-3 top-2.5 h-3.5 w-3.5 text-[#A99FA6]" />
              <input
                type="text"
                value={search}
                onChange={(e) => {
                  setSearch(e.target.value);
                  load(e.target.value);
                }}
                placeholder="Search questions or answers..."
                className="rounded-full border border-white/[0.08] bg-[#282328] py-1.5 pl-8 pr-4 text-xs text-[#F7F3EE] placeholder:text-[#A99FA6]/50 focus:border-[#F7B28B]/40 focus:outline-none"
              />
            </form>

            {entries.length > 0 && (
              <button
                type="button"
                onClick={handleClearAll}
                className="rounded-full border border-[#F26B6B]/30 bg-[#F26B6B]/10 px-3.5 py-1.5 text-xs font-semibold text-[#F26B6B] hover:bg-[#F26B6B]/20"
              >
                Clear All
              </button>
            )}
          </div>
        </div>

        <div className="mt-4 space-y-3">
          {loading && entries.length === 0 ? (
            <p className="py-12 text-center text-xs text-[#A99FA6]">Loading history...</p>
          ) : entries.length === 0 ? (
            <div className="rounded-[18px] bg-[#141214]/60 py-14 text-center">
              <p className="text-sm font-semibold text-[#F7F3EE]">No logged Q&A pairs yet</p>
              <p className="mt-1 text-xs text-[#A99FA6]">
                Generated answers during Interview Mode are saved here automatically.
              </p>
            </div>
          ) : (
            entries.map((entry) => (
              <article
                key={entry.id}
                className="rounded-[20px] border border-white/[0.08] bg-[#141214]/70 p-4"
              >
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="h-2 w-2 rounded-full bg-[#F7B28B]" />
                    <span className="rounded-full border border-white/[0.08] bg-[#282328] px-2.5 py-0.5 text-[10.5px] font-semibold text-[#C8B6FF]">
                      {TONE_LABELS[entry.tone] ?? entry.tone}
                    </span>
                    <span className="rounded-full border border-white/[0.08] bg-[#282328] px-2.5 py-0.5 text-[10.5px] font-semibold text-[#A7D7C5]">
                      {entry.answer_format === 'cue_cards' ? 'Cue Cards' : 'Natural Flow'}
                    </span>
                    <span className="text-[11px] text-[#A99FA6]">
                      {new Date(entry.created_at).toLocaleString()}
                    </span>
                  </div>

                  <div className="flex items-center gap-1.5">
                    <button
                      type="button"
                      onClick={() => handleCopy(entry.answer)}
                      title="Copy answer"
                      className="rounded-full border border-white/[0.08] bg-[#282328] p-1.5 text-[#A99FA6] hover:text-[#F7F3EE]"
                    >
                      <Copy className="h-3.5 w-3.5" />
                    </button>
                    <button
                      type="button"
                      onClick={() => handleRepush(entry)}
                      title="Push to phone"
                      className="rounded-full border border-white/[0.08] bg-[#282328] p-1.5 text-[#F7B28B] hover:border-[#F7B28B]/40"
                    >
                      <Send className="h-3.5 w-3.5" />
                    </button>
                    <button
                      type="button"
                      onClick={() => handleDelete(entry.id)}
                      title="Delete entry"
                      className="rounded-full border border-white/[0.08] bg-[#282328] p-1.5 text-[#A99FA6] hover:text-[#F26B6B]"
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  </div>
                </div>

                <h3 className="mt-2.5 text-sm font-bold text-[#F7F3EE]">
                  Q: {entry.question}
                </h3>
                <p className="mt-2 whitespace-pre-wrap text-[13.5px] leading-relaxed text-[#F7F3EE]/85">
                  {entry.answer}
                </p>
              </article>
            ))
          )}
        </div>
      </div>
    </div>
  );
}
