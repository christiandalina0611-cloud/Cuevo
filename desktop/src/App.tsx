import { useEffect, useState } from 'react';
import { ContextDrawer } from './components/ContextDrawer';
import { DesktopHubView } from './components/DesktopHubView';
import { HeaderBar, type DesktopTab } from './components/HeaderBar';
import { InterviewView } from './components/InterviewView';
import { PairingModal } from './components/PairingModal';
import { SessionHistoryView } from './components/SessionHistoryView';
import { SettingsDrawer } from './components/SettingsDrawer';
import { StudioScriptView } from './components/StudioScriptView';
import { useCuevoSocket } from './hooks/useCuevoSocket';
import { api } from './lib/api';
import { TONE_LABELS, type AnswerAction, type AnswerFormat } from './types';

export function App() {
  const [activeTab, setActiveTab] = useState<DesktopTab>('hub');
  const [answerFormat, setAnswerFormat] = useState<AnswerFormat>('cue_cards');
  const [pairingOpen, setPairingOpen] = useState(false);
  const [contextOpen, setContextOpen] = useState(false);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [historyRefresh, setHistoryRefresh] = useState(0);
  const [toast, setToast] = useState<string | null>(null);

  const socket = useCuevoSocket(() => {
    setHistoryRefresh((n) => n + 1);
  });

  useEffect(() => {
    if (socket.status?.answer_format) {
      setAnswerFormat(socket.status.answer_format);
    }
  }, [socket.status?.answer_format]);

  useEffect(() => {
    if (socket.notice) {
      showToast(socket.notice);
      socket.clearNotice();
    }
  }, [socket.notice]);

  useEffect(() => {
    if (socket.status?.hotkeys_available) return;

    const onKeyDown = (e: KeyboardEvent) => {
      if (!e.ctrlKey || !e.shiftKey) return;
      const key = e.key.toLowerCase();
      if (e.code === 'Space') {
        e.preventDefault();
        api.triggerAnswer('generate', answerFormat).catch(() => {});
      } else if (key === 's') {
        e.preventDefault();
        api.triggerAnswer('condense', answerFormat).catch(() => {});
      } else if (key === 'e') {
        e.preventDefault();
        api.triggerAnswer('expand', answerFormat).catch(() => {});
      } else if (key === 'r') {
        e.preventDefault();
        if (socket.status?.hotkey_r_mode === 'clear_prompt') {
          api.clearAnswer().catch(() => {});
        } else if (socket.status?.listening) {
          api.stopAudio().catch(() => {});
        } else {
          api.startAudio().catch((err) => {
            showToast(err instanceof Error ? err.message : 'Unable to start audio capture');
          });
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    socket.status?.hotkeys_available,
    socket.status?.hotkey_r_mode,
    socket.status?.listening,
    answerFormat,
  ]);

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => {
      setToast((curr) => (curr === msg ? null : curr));
    }, 3500);
  };

  const handleToggleListen = async () => {
    try {
      if (socket.status?.listening) {
        await api.stopAudio();
      } else {
        await api.startAudio();
      }
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Unable to start audio capture');
    }
  };

  const handleToggleAutoVad = async () => {
    const next = !(socket.status?.auto_vad ?? false);
    try {
      await api.updateSettings({ auto_vad: next });
      showToast(next ? 'Auto-VAD trigger enabled' : 'Switched to Manual trigger');
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Failed to update VAD');
    }
  };

  const handleChangeFormat = async (fmt: AnswerFormat) => {
    setAnswerFormat(fmt);
    try {
      await api.updateSettings({ default_answer_format: fmt });
    } catch {
      // ignore
    }
  };

  const handleTriggerAnswer = async (action: AnswerAction, question?: string) => {
    try {
      await api.triggerAnswer(action, answerFormat, question);
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Could not trigger answer');
    }
  };

  const handlePushAnswerToPhone = async () => {
    const text = socket.activeAnswer?.teleprompter_text || socket.activeAnswer?.text;
    if (!text) return;
    try {
      await api.pushScript(socket.activeAnswer?.question || 'Live Cue', text);
      showToast('Synced active answer to mobile teleprompter.');
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Failed to sync to phone');
    }
  };

  const activeToneLabel = socket.status
    ? TONE_LABELS[socket.status.active_tone]
    : 'Technical';

  return (
    <div className="min-h-screen bg-[#141214] text-[#F7F3EE]">
      <HeaderBar
        activeTab={activeTab}
        onTabChange={setActiveTab}
        connected={socket.connected}
        mobileCount={socket.mobileCount}
        webcamStatus={socket.webcamStatus}
        activeToneLabel={activeToneLabel}
        onOpenPairing={() => setPairingOpen(true)}
        onOpenContext={() => setContextOpen(true)}
        onOpenSettings={() => setSettingsOpen(true)}
      />

      <main>
        {activeTab === 'hub' && (
          <DesktopHubView
            status={socket.status}
            webcamStatus={socket.webcamStatus}
            mobileCount={socket.mobileCount}
            audioLevel={socket.audioLevel}
            onToggleListen={handleToggleListen}
            onOpenSettings={() => setSettingsOpen(true)}
            onOpenCopilotMonitor={() => setActiveTab('interview')}
            onNotify={showToast}
          />
        )}

        {activeTab === 'interview' && (
          <InterviewView
            status={socket.status}
            webcamStatus={socket.webcamStatus}
            audioLevel={socket.audioLevel}
            transcripts={socket.transcripts}
            interimTranscript={socket.interimTranscript}
            activeAnswer={socket.activeAnswer}
            isGenerating={socket.isGenerating}
            answerError={socket.answerError}
            mobileCount={socket.mobileCount}
            answerFormat={answerFormat}
            onChangeFormat={handleChangeFormat}
            onToggleListen={handleToggleListen}
            onToggleAutoVad={handleToggleAutoVad}
            onClearTranscript={() => api.clearTranscript()}
            onSendManualTranscript={async (t) => {
              await api.sendManualTranscript(t);
            }}
            onTriggerAnswer={handleTriggerAnswer}
            onClearAnswer={async () => {
              await api.clearAnswer();
            }}
            onPushToPhone={handlePushAnswerToPhone}
            onOpenPairing={() => setPairingOpen(true)}
          />
        )}

        {activeTab === 'studio' && (
          <StudioScriptView mobileCount={socket.mobileCount} onNotify={showToast} />
        )}

        {activeTab === 'history' && (
          <SessionHistoryView refreshSignal={historyRefresh} onNotify={showToast} />
        )}
      </main>

      <PairingModal
        open={pairingOpen}
        mobileCount={socket.mobileCount}
        onClose={() => setPairingOpen(false)}
      />

      <ContextDrawer
        open={contextOpen}
        onClose={() => setContextOpen(false)}
        onUpdated={() => {}}
        onNotify={showToast}
      />

      <SettingsDrawer
        open={settingsOpen}
        onClose={() => setSettingsOpen(false)}
        hotkeysAvailable={socket.status?.hotkeys_available ?? false}
        hotkeysReason={socket.status?.hotkeys_reason ?? 'Initializing'}
        onUpdated={() => {}}
        onNotify={showToast}
      />

      {toast && (
        <div className="fixed bottom-5 right-5 z-50 rounded-[18px] border border-white/[0.10] bg-[#241F24] px-4 py-3 text-xs font-medium text-[#F7F3EE]">
          {toast}
        </div>
      )}
    </div>
  );
}

export default App;
