import { useEffect, useRef, useState } from 'react';
import type {
  ActiveAnswer,
  AnswerFormat,
  ServiceStatus,
  Tone,
  TranscriptItem,
  WebcamStatus,
} from '../types';

export interface CuevoSocketState {
  connected: boolean;
  status: ServiceStatus | null;
  webcamStatus: WebcamStatus | null;
  audioLevel: number;
  transcripts: TranscriptItem[];
  interimTranscript: TranscriptItem | null;
  activeAnswer: ActiveAnswer | null;
  isGenerating: boolean;
  answerError: string | null;
  notice: string | null;
  mobileCount: number;
  clearNotice: () => void;
}

export function useCuevoSocket(onSessionLogged?: () => void): CuevoSocketState {
  const [connected, setConnected] = useState(false);
  const [status, setStatus] = useState<ServiceStatus | null>(null);
  const [webcamStatus, setWebcamStatus] = useState<WebcamStatus | null>(null);
  const [audioLevel, setAudioLevel] = useState(0);
  const [transcripts, setTranscripts] = useState<TranscriptItem[]>([]);
  const [interimTranscript, setInterimTranscript] = useState<TranscriptItem | null>(null);
  const [activeAnswer, setActiveAnswer] = useState<ActiveAnswer | null>(null);
  const [isGenerating, setIsGenerating] = useState(false);
  const [answerError, setAnswerError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [mobileCount, setMobileCount] = useState(0);

  const onSessionLoggedRef = useRef(onSessionLogged);
  onSessionLoggedRef.current = onSessionLogged;

  useEffect(() => {
    let ws: WebSocket | null = null;
    let reconnectTimer: number | null = null;
    let disposed = false;
    let pingTimer: number | null = null;

    const connect = () => {
      if (disposed) return;
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const url = `${proto}//${window.location.host}/ws/desktop`;
      ws = new WebSocket(url);

      ws.onopen = () => {
        if (disposed) return;
        setConnected(true);
        pingTimer = window.setInterval(() => {
          if (ws?.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ type: 'ping' }));
          }
        }, 20000);
      };

      ws.onmessage = (event) => {
        if (disposed) return;
        try {
          const msg = JSON.parse(event.data);
          switch (msg.type) {
            case 'status': {
              const s = msg.data as ServiceStatus;
              setStatus(s);
              if (s.webcam) {
                setWebcamStatus(s.webcam);
              }
              setMobileCount(s.mobile_count ?? 0);
              setTranscripts(s.transcript ?? []);
              setInterimTranscript(s.interim_transcript ?? null);
              if (s.active_answer) {
                setActiveAnswer(s.active_answer);
              }
              break;
            }
            case 'webcam_status': {
              setWebcamStatus(msg.data as WebcamStatus);
              break;
            }
            case 'clients': {
              setMobileCount(msg.mobile_count ?? 0);
              break;
            }
            case 'audio_level': {
              setAudioLevel(typeof msg.level === 'number' ? msg.level : 0);
              break;
            }
            case 'transcript': {
              const item = msg.item as TranscriptItem;
              if (!item?.text) break;
              if (item.is_final) {
                setInterimTranscript(null);
                setTranscripts((prev) => [...prev.slice(-79), item]);
              } else {
                setInterimTranscript(item);
              }
              break;
            }
            case 'transcript_clear': {
              setTranscripts([]);
              setInterimTranscript(null);
              break;
            }
            case 'answer_start': {
              setIsGenerating(true);
              setAnswerError(null);
              setActiveAnswer({
                id: msg.id,
                question: msg.question ?? '',
                text: '',
                teleprompter_text: '',
                format: (msg.format as AnswerFormat) ?? 'cue_cards',
                tone: msg.tone as Tone,
              });
              break;
            }
            case 'answer_delta': {
              setActiveAnswer((prev) => ({
                id: msg.id,
                question: prev?.question ?? '',
                text: msg.text ?? (prev?.text ?? '') + (msg.delta ?? ''),
                teleprompter_text: msg.teleprompter_text ?? msg.text ?? '',
                format: (msg.format as AnswerFormat) ?? prev?.format ?? 'cue_cards',
                tone: prev?.tone,
              }));
              break;
            }
            case 'answer_done': {
              setIsGenerating(false);
              setActiveAnswer({
                id: msg.id,
                question: msg.question ?? '',
                text: msg.text ?? '',
                teleprompter_text: msg.teleprompter_text ?? msg.text ?? '',
                format: (msg.format as AnswerFormat) ?? 'cue_cards',
                tone: msg.tone as Tone,
              });
              onSessionLoggedRef.current?.();
              break;
            }
            case 'answer_error': {
              setIsGenerating(false);
              setAnswerError(msg.error ?? 'Answer generation failed');
              break;
            }
            case 'answer_clear': {
              setIsGenerating(false);
              setAnswerError(null);
              setActiveAnswer(null);
              break;
            }
            case 'notice': {
              if (msg.message) setNotice(String(msg.message));
              break;
            }
            default:
              break;
          }
        } catch {
          // ignore malformed messages
        }
      };

      ws.onclose = () => {
        if (disposed) return;
        setConnected(false);
        if (pingTimer) window.clearInterval(pingTimer);
        reconnectTimer = window.setTimeout(connect, 1800);
      };

      ws.onerror = () => {
        ws?.close();
      };
    };

    connect();

    return () => {
      disposed = true;
      if (reconnectTimer) window.clearTimeout(reconnectTimer);
      if (pingTimer) window.clearInterval(pingTimer);
      ws?.close();
    };
  }, []);

  return {
    connected,
    status,
    webcamStatus,
    audioLevel,
    transcripts,
    interimTranscript,
    activeAnswer,
    isGenerating,
    answerError,
    notice,
    mobileCount,
    clearNotice: () => setNotice(null),
  };
}
