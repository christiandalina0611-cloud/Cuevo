import { useEffect, useRef, useState } from 'react';
import {
  AudioLines,
  Camera,
  CornerDownLeft,
  Eraser,
  Expand,
  Minimize2,
  Pause,
  Play,
  Send,
  Smartphone,
  Sparkles,
  Trash2,
} from 'lucide-react';
import type {
  ActiveAnswer,
  AnswerAction,
  AnswerFormat,
  ServiceStatus,
  TranscriptItem,
  WebcamStatus,
} from '../types';
import { TONE_LABELS } from '../types';

interface InterviewViewProps {
  status: ServiceStatus | null;
  webcamStatus: WebcamStatus | null;
  audioLevel: number;
  transcripts: TranscriptItem[];
  interimTranscript: TranscriptItem | null;
  activeAnswer: ActiveAnswer | null;
  isGenerating: boolean;
  answerError: string | null;
  mobileCount: number;
  answerFormat: AnswerFormat;
  onChangeFormat: (fmt: AnswerFormat) => void;
  onToggleListen: () => void;
  onToggleAutoVad: () => void;
  onClearTranscript: () => void;
  onSendManualTranscript: (text: string) => Promise<void>;
  onTriggerAnswer: (action: AnswerAction, question?: string) => Promise<void>;
  onClearAnswer: () => Promise<void>;
  onPushToPhone: () => Promise<void>;
  onOpenPairing: () => void;
}

export function InterviewView({
  status,
  webcamStatus,
  audioLevel,
  transcripts,
  interimTranscript,
  activeAnswer,
  isGenerating,
  answerError,
  mobileCount,
  answerFormat,
  onChangeFormat,
  onToggleListen,
  onToggleAutoVad,
  onClearTranscript,
  onSendManualTranscript,
  onTriggerAnswer,
  onClearAnswer,
  onPushToPhone,
  onOpenPairing,
}: InterviewViewProps) {
  const [manualInput, setManualInput] = useState('');
  const transcriptEndRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    transcriptEndRef.current?.scrollIntoView({ behavior: 'smooth' });
  }, [transcripts.length, interimTranscript?.text]);

  const handleManualSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const clean = manualInput.trim();
    if (!clean) return;
    setManualInput('');
    await onSendManualTranscript(clean);
    await onTriggerAnswer('generate', clean);
  };

  const listening = status?.listening ?? false;
  const autoVad = status?.auto_vad ?? false;
  const isStreaming = Boolean(webcamStatus?.streaming);
  const toneLabel = status ? TONE_LABELS[status.active_tone] : 'Technical';
  const deviceName =
    status?.active_device?.name ??
    (status?.audio_backend === 'none'
      ? 'No host loopback audio detected'
      : 'Default system loopback');

  const cueLines = (activeAnswer?.text ?? '')
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean);

  return (
    <div className="mx-auto grid max-w-[1440px] grid-cols-1 gap-5 px-5 py-5 lg:grid-cols-12">
      {/* LEFT COLUMN: Webcam Preview Stage + Live Interviewer Transcript */}
      <div className="flex flex-col gap-5 lg:col-span-5">
        {/* Webcam Preview Stage */}
        <section className="cuevo-card p-4">
          <div className="mb-3 flex items-center justify-between">
            <div className="flex items-center gap-2">
              <span
                className={`h-2 w-2 rounded-full ${
                  isStreaming ? 'bg-[#A7D7C5]' : 'bg-[#C8B6FF]'
                }`}
              />
              <h2 className="text-sm font-bold tracking-[-0.01em] text-[#F7F3EE]">
                Webcam Preview
              </h2>
              <span className="rounded-full border border-white/[0.08] bg-[#282328] px-2 py-0.5 text-[10.5px] font-semibold text-[#A99FA6]">
                {isStreaming
                  ? `${webcamStatus?.fps ?? 0} FPS`
                  : 'Virtual Cam Standby'}
              </span>
            </div>

            <button
              type="button"
              onClick={onOpenPairing}
              className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-2.5 py-1 text-[11px] font-semibold text-[#F7F3EE] hover:border-[#F7B28B]/40"
            >
              <span
                className={`h-1.5 w-1.5 rounded-full ${
                  mobileCount > 0 ? 'bg-[#A7D7C5]' : 'bg-[#F7B28B]'
                }`}
              />
              {mobileCount > 0 ? 'Phone Linked' : 'Link Phone'}
            </button>
          </div>

          {isStreaming ? (
            <div className="overflow-hidden rounded-[18px] border border-white/[0.08] bg-[#141214]">
              <img
                src="/api/webcam/stream"
                alt="Phone webcam feed"
                className="aspect-video w-full object-contain"
              />
            </div>
          ) : (
            <div className="flex h-36 flex-col items-center justify-center rounded-[18px] border border-dashed border-white/[0.10] bg-[#141214]/80 px-4 text-center">
              <div className="mb-2 flex h-10 w-10 items-center justify-center rounded-2xl border border-white/[0.08] bg-[#282328]">
                <Camera className="h-5 w-5 text-[#A99FA6]" />
              </div>
              <p className="text-xs font-semibold text-[#F7F3EE]">
                Phone-to-OBS Virtual Camera Stage
              </p>
              <p className="mt-1 max-w-xs text-[11.5px] leading-relaxed text-[#A99FA6]">
                {webcamStatus?.virtual_cam_status ??
                  'Enable PC Cam in Cuevo Mobile to stream video here.'}
              </p>
            </div>
          )}
        </section>

        {/* Live Interviewer Transcript */}
        <section className="cuevo-card flex min-h-[420px] flex-1 flex-col p-4">
          <div className="flex flex-wrap items-center justify-between gap-2 pb-3 border-b border-white/[0.06]">
            <div className="flex items-center gap-2.5 min-w-0">
              <span
                className={`h-2.5 w-2.5 shrink-0 rounded-full ${
                  listening ? 'bg-[#A7D7C5]' : 'bg-[#A99FA6]/40'
                }`}
              />
              <div className="min-w-0">
                <h2 className="text-sm font-bold tracking-[-0.01em] text-[#F7F3EE]">
                  Live Interviewer Transcript
                </h2>
                <p className="truncate text-[11.5px] text-[#A99FA6]">{deviceName}</p>
              </div>
            </div>

            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={onToggleAutoVad}
                title="Switch between Manual-first (default) and Auto-VAD trigger"
                className={`rounded-full border px-2.5 py-1 text-[11px] font-bold transition-colors ${
                  autoVad
                    ? 'border-[#A7D7C5]/40 bg-[#A7D7C5]/15 text-[#A7D7C5]'
                    : 'border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]'
                }`}
              >
                {autoVad ? 'Auto-VAD On' : 'Manual Trigger'}
              </button>

              <button
                type="button"
                onClick={onToggleListen}
                title="Pause or resume system loopback listening (Ctrl+Shift+R)"
                className={`flex items-center gap-1.5 rounded-full px-3 py-1 text-[11.5px] font-bold transition-colors ${
                  listening
                    ? 'border border-white/[0.10] bg-[#282328] text-[#F7F3EE]'
                    : 'bg-[#F7B28B] text-[#1A1412]'
                }`}
              >
                {listening ? (
                  <>
                    <Pause className="h-3 w-3" />
                    <span>Pause</span>
                  </>
                ) : (
                  <>
                    <Play className="h-3 w-3" />
                    <span>Listen</span>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={onClearTranscript}
                title="Clear transcript"
                className="flex h-7 w-7 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]"
              >
                <Trash2 className="h-3.5 w-3.5" />
              </button>
            </div>
          </div>

          {/* Audio Loopback Meter */}
          <div className="mt-3 flex items-center gap-2.5">
            <AudioLines className="h-3.5 w-3.5 text-[#A7D7C5]" />
            <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-white/[0.08]">
              <div
                className="h-full rounded-full bg-[#A7D7C5] transition-all duration-100"
                style={{ width: `${Math.min(100, Math.round(audioLevel * 100))}%` }}
              />
            </div>
            <span className="w-9 text-right text-[11px] font-semibold tabular-nums text-[#A99FA6]">
              {Math.round(audioLevel * 100)}%
            </span>
          </div>

          {/* Transcript Scroll Feed */}
          <div className="mt-3 flex-1 space-y-2.5 overflow-y-auto pr-1 max-h-[320px]">
            {transcripts.length === 0 && !interimTranscript ? (
              <div className="flex h-44 flex-col items-center justify-center rounded-[18px] bg-[#141214]/60 px-4 text-center">
                <p className="text-xs font-semibold text-[#F7F3EE]">
                  Waiting for interviewer audio
                </p>
                <p className="mt-1 text-[11.5px] leading-relaxed text-[#A99FA6]">
                  Press <span className="text-[#F7B28B] font-semibold">Listen</span> for WASAPI/BlackHole loopback capture, or type a question below to test right away.
                </p>
              </div>
            ) : (
              <>
                {transcripts.map((item) => (
                  <div
                    key={item.id}
                    className="group flex items-start justify-between gap-2 rounded-[16px] border border-white/[0.06] bg-[#282328]/60 px-3.5 py-2.5"
                  >
                    <p className="text-[13.5px] leading-relaxed text-[#F7F3EE]">
                      {item.text}
                    </p>
                    <button
                      type="button"
                      onClick={() => onTriggerAnswer('generate', item.text)}
                      title="Generate answer for this line"
                      className="shrink-0 rounded-full border border-white/[0.08] bg-[#1E1B1E] px-2 py-0.5 text-[10.5px] font-semibold text-[#F7B28B] opacity-0 transition-opacity group-hover:opacity-100"
                    >
                      Ask
                    </button>
                  </div>
                ))}
                {interimTranscript && (
                  <div className="rounded-[16px] border border-[#F7B28B]/25 bg-[#2A1E16]/60 px-3.5 py-2.5">
                    <p className="text-[13.5px] italic leading-relaxed text-[#A99FA6]">
                      {interimTranscript.text}
                    </p>
                  </div>
                )}
                <div ref={transcriptEndRef} />
              </>
            )}
          </div>

          {/* Quick Manual Prompt Input */}
          <form onSubmit={handleManualSubmit} className="mt-3 flex items-center gap-2 pt-2 border-t border-white/[0.06]">
            <input
              type="text"
              value={manualInput}
              onChange={(e) => setManualInput(e.target.value)}
              placeholder="Type or simulate an interviewer question..."
              className="cuevo-input flex-1 py-2 text-xs"
            />
            <button
              type="submit"
              className="flex items-center gap-1.5 rounded-full bg-[#F7B28B] px-3.5 py-2 text-xs font-bold text-[#1A1412] transition-opacity hover:opacity-90"
            >
              <span>Ask</span>
              <CornerDownLeft className="h-3 w-3" />
            </button>
          </form>
        </section>
      </div>

      {/* RIGHT COLUMN: Live AI Answer Stage */}
      <div className="lg:col-span-7">
        <section className="cuevo-card flex h-full min-h-[600px] flex-col p-5">
          {/* Header */}
          <div className="flex flex-wrap items-center justify-between gap-3 border-b border-white/[0.06] pb-4">
            <div className="flex items-center gap-2.5">
              <span
                className={`h-2.5 w-2.5 rounded-full ${
                  isGenerating ? 'animate-pulse bg-[#F7B28B]' : 'bg-[#A7D7C5]'
                }`}
              />
              <div>
                <h2 className="text-base font-bold tracking-[-0.02em] text-[#F7F3EE]">
                  Live AI Answer Stage
                </h2>
                <p className="text-xs text-[#A99FA6]">
                  {isGenerating
                    ? 'Streaming tokens to desktop & mobile...'
                    : `Tone: ${toneLabel} · Ready for voice-tracking`}
                </p>
              </div>
            </div>

            <div className="flex items-center gap-2">
              {/* Format Toggle: Cue Cards vs Natural Flow */}
              <div className="flex items-center rounded-full border border-white/[0.08] bg-[#141214] p-0.5">
                <button
                  type="button"
                  onClick={() => onChangeFormat('cue_cards')}
                  className={`rounded-full px-3 py-1 text-xs font-bold transition-colors ${
                    answerFormat === 'cue_cards'
                      ? 'bg-[#F7B28B] text-[#1A1412]'
                      : 'text-[#A99FA6] hover:text-[#F7F3EE]'
                  }`}
                >
                  Cue Cards
                </button>
                <button
                  type="button"
                  onClick={() => onChangeFormat('natural_flow')}
                  className={`rounded-full px-3 py-1 text-xs font-bold transition-colors ${
                    answerFormat === 'natural_flow'
                      ? 'bg-[#F7B28B] text-[#1A1412]'
                      : 'text-[#A99FA6] hover:text-[#F7F3EE]'
                  }`}
                >
                  Natural Flow
                </button>
              </div>

              {mobileCount > 0 && (
                <span className="flex items-center gap-1 rounded-full border border-[#A7D7C5]/30 bg-[#A7D7C5]/10 px-2.5 py-1 text-[11px] font-semibold text-[#A7D7C5]">
                  <Smartphone className="h-3 w-3" />
                  Synced
                </span>
              )}
            </div>
          </div>

          {/* Active Question Banner */}
          {activeAnswer?.question && (
            <div className="mt-4 rounded-[18px] border border-white/[0.06] bg-[#141214]/70 px-4 py-2.5">
              <span className="text-[10.5px] font-bold uppercase tracking-wider text-[#A99FA6]">
                Prompt
              </span>
              <p className="mt-0.5 text-xs font-medium text-[#F7F3EE]">
                {activeAnswer.question}
              </p>
            </div>
          )}

          {/* Error Notice */}
          {answerError && (
            <div className="mt-4 rounded-[18px] border border-[#F26B6B]/40 bg-[#F26B6B]/10 px-4 py-3 text-xs font-medium text-[#F7F3EE]">
              {answerError}
            </div>
          )}

          {/* Signature VoicePrompter Reading Guide Stage */}
          <div className="mt-4 flex-1 overflow-y-auto rounded-[20px] border border-white/[0.06] bg-[#141214]/75 p-5">
            {!activeAnswer?.text && !isGenerating ? (
              <div className="flex h-full min-h-[280px] flex-col items-center justify-center text-center">
                <div className="mb-3 flex h-14 w-14 items-center justify-center rounded-full border border-[#F7B28B]/25 bg-[#F7B28B]/10">
                  <Sparkles className="h-6 w-6 text-[#F7B28B]" />
                </div>
                <h3 className="text-base font-bold text-[#F7F3EE]">
                  Ready when you trigger
                </h3>
                <p className="mt-1.5 max-w-md text-xs leading-relaxed text-[#A99FA6]">
                  Press <kbd className="rounded bg-[#282328] px-1.5 py-0.5 font-mono text-[11px] text-[#F7B28B]">Ctrl + Shift + Space</kbd> or click <span className="font-semibold text-[#F7F3EE]">Generate Answer</span> to stream tailored cues straight to this stage and your phone teleprompter.
                </p>
              </div>
            ) : answerFormat === 'cue_cards' ? (
              <div className="space-y-3">
                {cueLines.map((line, idx) => {
                  const cleanLine = line.replace(/^[-•*]\s*/, '');
                  const tagMatch = cleanLine.match(/^\[([^\]]+)\]\s*(.*)$/);
                  const tag = tagMatch?.[1];
                  const body = tagMatch ? tagMatch[2] : cleanLine;
                  const isFirst = idx === 0;
                  return (
                    <div
                      key={`${idx}-${body.slice(0, 12)}`}
                      className={`relative flex items-start gap-3 rounded-[16px] px-4 py-3.5 transition-colors ${
                        isFirst
                          ? 'border-y border-[#F7B28B]/30 bg-[#F7B28B]/[0.09]'
                          : 'border border-white/[0.06] bg-[#1E1B1E]'
                      }`}
                    >
                      {isFirst && (
                        <span className="absolute left-0 top-2.5 bottom-2.5 w-[3.5px] rounded-r-full bg-[#F7B28B]" />
                      )}
                      <span className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-[#F7B28B]" />
                      <div className="flex-1 text-[17px] font-semibold leading-relaxed text-[#FFFDF9]">
                        {tag && (
                          <span className="mr-2 inline-block rounded-full border border-[#C8B6FF]/35 bg-[#C8B6FF]/15 px-2.5 py-0.5 text-[11px] font-bold uppercase tracking-wide text-[#C8B6FF] align-middle">
                            {tag}
                          </span>
                        )}
                        <span>{body}</span>
                      </div>
                    </div>
                  );
                })}
                {isGenerating && cueLines.length === 0 && (
                  <p className="text-sm text-[#A99FA6]">Drafting cue cards...</p>
                )}
              </div>
            ) : (
              /* Natural Flow Teleprompter Preview with Peach Reading Guide */
              <div className="relative rounded-[18px] border-y border-[#F7B28B]/30 bg-[#F7B28B]/[0.06] px-5 py-5">
                <span className="absolute left-0 top-4 bottom-4 w-[3.5px] rounded-r-full bg-[#F7B28B]" />
                <span className="absolute right-0 top-4 bottom-4 w-[3.5px] rounded-l-full bg-[#F7B28B]" />
                <p className="whitespace-pre-wrap text-[21px] font-semibold leading-[1.6] text-[#FFFDF9]">
                  {activeAnswer?.teleprompter_text || activeAnswer?.text || 'Streaming answer...'}
                </p>
              </div>
            )}
          </div>

          {/* Action Dock + Hotkey Legend */}
          <div className="mt-4 flex flex-wrap items-center justify-between gap-2.5 pt-2">
            <div className="flex flex-wrap items-center gap-2">
              <button
                type="button"
                onClick={() => onTriggerAnswer('generate')}
                className="flex items-center gap-2 rounded-full bg-[#F7B28B] px-5 py-2.5 text-xs font-bold text-[#1A1412] transition-opacity hover:opacity-90"
              >
                <Sparkles className="h-3.5 w-3.5" />
                <span>Generate Answer</span>
                <span className="rounded-full bg-[#1A1412]/15 px-2 py-0.5 text-[10px] font-bold">
                  Ctrl+Shift+Space
                </span>
              </button>

              <button
                type="button"
                onClick={() => onTriggerAnswer('condense')}
                disabled={!activeAnswer?.text}
                className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2.5 text-xs font-semibold text-[#F7F3EE] transition-colors hover:border-[#F7B28B]/40 disabled:opacity-40"
              >
                <Minimize2 className="h-3.5 w-3.5 text-[#F7B28B]" />
                <span>Condense</span>
                <span className="text-[10px] text-[#A99FA6]">S</span>
              </button>

              <button
                type="button"
                onClick={() => onTriggerAnswer('expand')}
                disabled={!activeAnswer?.text}
                className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2.5 text-xs font-semibold text-[#F7F3EE] transition-colors hover:border-[#F7B28B]/40 disabled:opacity-40"
              >
                <Expand className="h-3.5 w-3.5 text-[#A7D7C5]" />
                <span>Expand</span>
                <span className="text-[10px] text-[#A99FA6]">E</span>
              </button>

              <button
                type="button"
                onClick={onClearAnswer}
                className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2.5 text-xs font-semibold text-[#A99FA6] transition-colors hover:text-[#F7F3EE]"
              >
                <Eraser className="h-3.5 w-3.5" />
                <span>Clear</span>
              </button>
            </div>

            {activeAnswer?.text && (
              <button
                type="button"
                onClick={onPushToPhone}
                className="flex items-center gap-1.5 rounded-full border border-[#A7D7C5]/35 bg-[#A7D7C5]/15 px-3.5 py-2 text-xs font-bold text-[#A7D7C5] transition-colors hover:bg-[#A7D7C5]/25"
              >
                <Send className="h-3.5 w-3.5" />
                <span>Re-sync to Phone</span>
              </button>
            )}
          </div>
        </section>
      </div>
    </div>
  );
}
