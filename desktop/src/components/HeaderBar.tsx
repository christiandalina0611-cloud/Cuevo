import { useState } from 'react';
import {
  Camera,
  ChevronDown,
  FileText,
  History,
  Mic,
  QrCode,
  Settings2,
  Smartphone,
  Sparkles,
} from 'lucide-react';
import type { WebcamStatus } from '../types';

export type DesktopTab = 'hub' | 'interview' | 'studio' | 'history';

interface HeaderBarProps {
  activeTab: DesktopTab;
  onTabChange: (tab: DesktopTab) => void;
  connected: boolean;
  mobileCount: number;
  webcamStatus: WebcamStatus | null;
  activeToneLabel: string;
  onOpenPairing: () => void;
  onOpenContext: () => void;
  onOpenSettings: () => void;
}

export function HeaderBar({
  activeTab,
  onTabChange,
  connected,
  mobileCount,
  webcamStatus,
  activeToneLabel,
  onOpenPairing,
  onOpenContext,
  onOpenSettings,
}: HeaderBarProps) {
  const [toolsOpen, setToolsOpen] = useState(false);

  const isStreaming = Boolean(webcamStatus?.streaming);

  return (
    <header className="sticky top-0 z-30 border-b border-white/[0.08] bg-[#141214]/90 backdrop-blur-md">
      <div className="mx-auto flex max-w-[1440px] flex-wrap items-center justify-between gap-3 px-5 py-3.5">
        {/* Brand */}
        <button
          type="button"
          onClick={() => onTabChange('hub')}
          className="flex items-center gap-3 text-left"
        >
          <div className="flex h-[38px] w-[38px] items-center justify-center rounded-[12px] border border-[#F7B28B]/30 bg-[#F7B28B]/15">
            <Mic className="h-5 w-5 text-[#F7B28B]" />
          </div>
          <div>
            <div className="flex items-center gap-2">
              <h1 className="text-[20px] font-bold tracking-[-0.03em] text-[#F7F3EE] leading-none">
                Cuevo
              </h1>
              <span className="rounded-full border border-white/[0.08] bg-[#282328] px-2 py-0.5 text-[10.5px] font-semibold tracking-wide text-[#A99FA6]">
                {activeToneLabel}
              </span>
            </div>
            <p className="mt-1 flex items-center gap-1.5 text-[12px] font-medium text-[#A99FA6]">
              <span
                className={`inline-block h-1.5 w-1.5 rounded-full ${
                  connected ? 'bg-[#A7D7C5]' : 'bg-[#F26B6B]'
                }`}
              />
              {connected ? 'Hub ready in background' : 'Reconnecting to backend...'}
            </p>
          </div>
        </button>

        {/* Minimal Primary Pill Bar */}
        <nav
          aria-label="Workspace mode"
          className="flex items-center rounded-full border border-white/[0.08] bg-[#1E1B1E] p-1"
        >
          <TabPill
            active={activeTab === 'hub'}
            onClick={() => onTabChange('hub')}
            icon={<QrCode className="h-3.5 w-3.5" />}
            label="QR & Webcam"
          />
          <TabPill
            active={activeTab === 'interview'}
            onClick={() => onTabChange('interview')}
            icon={<Sparkles className="h-3.5 w-3.5" />}
            label="Monitor"
          />
        </nav>

        {/* Compact Status & Tools Menu */}
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={onOpenPairing}
            className={`flex items-center gap-2 rounded-full border px-3.5 py-2 text-xs font-semibold transition-colors ${
              mobileCount > 0
                ? 'border-[#A7D7C5]/35 bg-[#A7D7C5]/10 text-[#F7F3EE]'
                : 'border-white/[0.08] bg-[#282328] text-[#F7F3EE] hover:border-[#F7B28B]/40'
            }`}
          >
            <span
              className={`h-2 w-2 rounded-full ${
                mobileCount > 0 ? 'bg-[#A7D7C5]' : 'bg-[#F7B28B]'
              }`}
            />
            <Smartphone className="h-3.5 w-3.5 text-[#A99FA6]" />
            <span>{mobileCount > 0 ? `${mobileCount} Phone` : 'Pair QR'}</span>
          </button>

          {isStreaming && (
            <button
              type="button"
              onClick={() => onTabChange('hub')}
              className="hidden sm:flex items-center gap-1.5 rounded-full border border-[#C8B6FF]/35 bg-[#C8B6FF]/10 px-3 py-2 text-xs font-semibold text-[#C8B6FF]"
            >
              <Camera className="h-3.5 w-3.5" />
              <span>{webcamStatus?.virtual_cam_active ? 'Virtual Cam Live' : 'Cam Live'}</span>
            </button>
          )}

          {/* Tucked Tools Menu */}
          <div className="relative">
            <button
              type="button"
              onClick={() => setToolsOpen((v) => !v)}
              className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2 text-xs font-semibold text-[#F7F3EE] hover:border-[#F7B28B]/40"
            >
              <span>Tools</span>
              <ChevronDown className="h-3.5 w-3.5 text-[#A99FA6]" />
            </button>
            {toolsOpen && (
              <>
                <div
                  className="fixed inset-0 z-30"
                  onClick={() => setToolsOpen(false)}
                />
                <div className="absolute right-0 z-40 mt-2 w-52 rounded-[18px] border border-white/[0.10] bg-[#1E1B1E] p-1.5 shadow-xl">
                  <MenuButton
                    icon={<FileText className="h-3.5 w-3.5 text-[#F7B28B]" />}
                    label="Studio Scripts"
                    onClick={() => {
                      setToolsOpen(false);
                      onTabChange('studio');
                    }}
                  />
                  <MenuButton
                    icon={<History className="h-3.5 w-3.5 text-[#A7D7C5]" />}
                    label="Session History"
                    onClick={() => {
                      setToolsOpen(false);
                      onTabChange('history');
                    }}
                  />
                  <MenuButton
                    icon={<Sparkles className="h-3.5 w-3.5 text-[#C8B6FF]" />}
                    label="Resume & Context"
                    onClick={() => {
                      setToolsOpen(false);
                      onOpenContext();
                    }}
                  />
                  <MenuButton
                    icon={<Settings2 className="h-3.5 w-3.5 text-[#A99FA6]" />}
                    label="Audio, Hotkeys & Cam"
                    onClick={() => {
                      setToolsOpen(false);
                      onOpenSettings();
                    }}
                  />
                </div>
              </>
            )}
          </div>

          <button
            type="button"
            onClick={onOpenSettings}
            aria-label="Open Settings"
            className="flex h-9 w-9 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#F7F3EE] transition-colors hover:border-[#F7B28B]/40"
          >
            <Settings2 className="h-4 w-4" />
          </button>
        </div>
      </div>
    </header>
  );
}

function MenuButton({
  icon,
  label,
  onClick,
}: {
  icon: React.ReactNode;
  label: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="flex w-full items-center gap-2.5 rounded-[12px] px-3 py-2 text-left text-xs font-semibold text-[#F7F3EE] hover:bg-[#282328]"
    >
      {icon}
      <span>{label}</span>
    </button>
  );
}

function TabPill({
  active,
  onClick,
  icon,
  label,
}: {
  active: boolean;
  onClick: () => void;
  icon: React.ReactNode;
  label: string;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`flex items-center gap-1.5 rounded-full px-3.5 py-1.5 text-xs font-bold transition-all ${
        active
          ? 'bg-[#F7B28B] text-[#1A1412]'
          : 'text-[#A99FA6] hover:text-[#F7F3EE]'
      }`}
    >
      {icon}
      <span>{label}</span>
    </button>
  );
}
