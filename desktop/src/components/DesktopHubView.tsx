import { useEffect, useState } from 'react';
import {
  Camera,
  FlipHorizontal2,
  Mic,
  MicOff,
  Radio,
  RefreshCw,
  Settings2,
  Smartphone,
  Sparkles,
  Video,
  VideoOff,
  Wifi,
} from 'lucide-react';
import { QRCodeSVG } from 'qrcode.react';
import { api } from '../lib/api';
import type { PairingInfo, ServiceStatus, WebcamStatus } from '../types';

interface DesktopHubViewProps {
  status: ServiceStatus | null;
  webcamStatus: WebcamStatus | null;
  mobileCount: number;
  audioLevel: number;
  onToggleListen: () => void;
  onOpenSettings: () => void;
  onOpenCopilotMonitor: () => void;
  onNotify: (msg: string) => void;
}

export function DesktopHubView({
  status,
  webcamStatus,
  mobileCount,
  audioLevel,
  onToggleListen,
  onOpenSettings,
  onOpenCopilotMonitor,
  onNotify,
}: DesktopHubViewProps) {
  const [pairing, setPairing] = useState<PairingInfo | null>(null);
  const [rotating, setRotating] = useState(false);
  const [streamEpoch, setStreamEpoch] = useState(1);

  const loadPairing = async () => {
    try {
      const next = await api.getPairing();
      setPairing(next);
    } catch {
      // ignore initial retry errors
    }
  };

  useEffect(() => {
    loadPairing();
  }, []);

  useEffect(() => {
    if (webcamStatus?.streaming) {
      setStreamEpoch((e) => e + 1);
    }
  }, [webcamStatus?.streaming]);

  const handleSelectAdapter = async (ip: string) => {
    try {
      const next = await api.setPairingHost(ip);
      setPairing(next);
      onNotify(`QR updated to ${ip}`);
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Unable to switch adapter');
    }
  };

  const handleRotatePin = async () => {
    setRotating(true);
    try {
      const next = await api.rotatePin();
      setPairing(next);
    } finally {
      setRotating(false);
    }
  };

  const handleToggleMirror = async () => {
    try {
      await api.updateWebcamConfig({ mirror: !(webcamStatus?.mirror ?? false) });
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Unable to update mirror');
    }
  };

  const handleToggleVirtualCam = async () => {
    try {
      const nextEnabled = !(webcamStatus?.virtual_cam_enabled ?? true);
      await api.updateWebcamConfig({ virtual_cam_enabled: nextEnabled });
    } catch (err) {
      onNotify(err instanceof Error ? err.message : 'Unable to toggle virtual camera');
    }
  };

  const adapters = pairing?.adapters ?? [];
  const isStreaming = Boolean(webcamStatus?.streaming);
  const vcamEnabled = webcamStatus?.virtual_cam_enabled ?? true;
  const vcamActive = Boolean(webcamStatus?.virtual_cam_active);
  const listening = Boolean(status?.listening);

  return (
    <div className="mx-auto flex max-w-[1160px] flex-col gap-5 px-5 py-6">
      <div className="grid grid-cols-1 gap-5 lg:grid-cols-12">
        {/* PRIMARY QR PAIRING CARD */}
        <section className="cuevo-card flex flex-col justify-between p-6 lg:col-span-5">
          <div>
            <div className="flex items-center justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <div className="flex h-10 w-10 items-center justify-center rounded-2xl border border-[#F7B28B]/30 bg-[#F7B28B]/15">
                  <Smartphone className="h-5 w-5 text-[#F7B28B]" />
                </div>
                <div>
                  <h2 className="text-lg font-bold tracking-[-0.02em] text-[#F7F3EE]">
                    Pair Your Phone
                  </h2>
                  <p className="text-xs text-[#A99FA6]">
                    Scan in Cuevo Mobile on the same Wi-Fi
                  </p>
                </div>
              </div>

              <span
                className={`flex items-center gap-1.5 rounded-full border px-3 py-1 text-[11px] font-bold ${
                  mobileCount > 0
                    ? 'border-[#A7D7C5]/40 bg-[#A7D7C5]/15 text-[#A7D7C5]'
                    : 'border-[#F7B28B]/30 bg-[#F7B28B]/10 text-[#F7B28B]'
                }`}
              >
                <span
                  className={`h-1.5 w-1.5 rounded-full ${
                    mobileCount > 0 ? 'bg-[#A7D7C5]' : 'animate-pulse bg-[#F7B28B]'
                  }`}
                />
                {mobileCount > 0 ? `${mobileCount} Linked` : 'Waiting'}
              </span>
            </div>

            {/* Crisp QR Surface */}
            <div className="mt-5 flex justify-center">
              <div className="rounded-[22px] bg-[#F7F3EE] p-4">
                {pairing ? (
                  <QRCodeSVG
                    value={pairing.qr_payload}
                    size={208}
                    bgColor="#F7F3EE"
                    fgColor="#141214"
                    level="M"
                  />
                ) : (
                  <div className="h-[208px] w-[208px] animate-pulse rounded-xl bg-black/10" />
                )}
              </div>
            </div>

            {/* Adapter Selector & Manual Code */}
            <div className="mt-5 space-y-3 rounded-[18px] border border-white/[0.08] bg-[#141214] p-4">
              <div>
                <div className="mb-1.5 flex items-center justify-between text-[11px] font-semibold text-[#A99FA6]">
                  <span className="flex items-center gap-1.5">
                    <Wifi className="h-3.5 w-3.5 text-[#F7B28B]" />
                    PC Network Adapter
                  </span>
                  <span className="font-mono text-[#F7F3EE]">
                    {pairing ? `:${pairing.port}` : ''}
                  </span>
                </div>
                {adapters.length > 0 ? (
                  <select
                    value={pairing?.host ?? ''}
                    onChange={(e) => handleSelectAdapter(e.target.value)}
                    aria-label="Select LAN IP adapter"
                    className="cuevo-input py-2 text-xs font-mono"
                  >
                    {adapters.map((a) => (
                      <option key={a.ip} value={a.ip}>
                        {a.ip} — {a.name}
                        {a.is_virtual ? ' (Virtual)' : a.is_default_route ? ' (Primary)' : ''}
                      </option>
                    ))}
                  </select>
                ) : (
                  <div className="font-mono text-xs font-semibold text-[#F7F3EE]">
                    {pairing ? `${pairing.host}:${pairing.port}` : 'Detecting LAN IP...'}
                  </div>
                )}
              </div>

              <div className="flex items-center justify-between border-t border-white/[0.06] pt-3">
                <span className="text-xs text-[#A99FA6]">4-Digit Pairing PIN</span>
                <div className="flex items-center gap-2.5">
                  <span className="font-mono text-2xl font-extrabold tracking-[0.22em] text-[#F7B28B] tabular-nums">
                    {pairing?.pin ?? '----'}
                  </span>
                  <button
                    type="button"
                    onClick={handleRotatePin}
                    disabled={rotating}
                    title="Rotate Pairing PIN"
                    className="flex h-8 w-8 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]"
                  >
                    <RefreshCw className={`h-3.5 w-3.5 ${rotating ? 'animate-spin' : ''}`} />
                  </button>
                </div>
              </div>
            </div>
          </div>

          {status?.active_profile_name && (
            <div className="mt-4 flex items-center justify-between rounded-full border border-white/[0.08] bg-[#282328]/70 px-3.5 py-2 text-xs">
              <span className="text-[#A99FA6]">Synced Profile</span>
              <span className="truncate font-semibold text-[#F7F3EE] max-w-[200px]">
                {status.active_profile_name}
              </span>
            </div>
          )}
        </section>

        {/* PHONE WEBCAM & VIRTUAL CAMERA HUB */}
        <section className="cuevo-card flex flex-col justify-between p-6 lg:col-span-7">
          <div>
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <div className="flex h-10 w-10 items-center justify-center rounded-2xl border border-[#C8B6FF]/30 bg-[#C8B6FF]/15">
                  <Camera className="h-5 w-5 text-[#C8B6FF]" />
                </div>
                <div>
                  <div className="flex items-center gap-2">
                    <h2 className="text-lg font-bold tracking-[-0.02em] text-[#F7F3EE]">
                      Phone Webcam & Virtual Cam
                    </h2>
                    {isStreaming && (
                      <span className="rounded-full bg-[#A7D7C5]/15 px-2.5 py-0.5 text-[11px] font-bold text-[#A7D7C5] tabular-nums">
                        LIVE · {webcamStatus?.fps ?? 0} FPS
                      </span>
                    )}
                  </div>
                  <p className="text-xs text-[#A99FA6]">
                    Low-latency video-only feed routed to your PC virtual camera
                  </p>
                </div>
              </div>

              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={handleToggleMirror}
                  title="Flip preview & virtual camera horizontally"
                  className={`flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-xs font-semibold transition-colors ${
                    webcamStatus?.mirror
                      ? 'border-[#F7B28B]/40 bg-[#F7B28B]/15 text-[#F7B28B]'
                      : 'border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]'
                  }`}
                >
                  <FlipHorizontal2 className="h-3.5 w-3.5" />
                  <span>Mirror</span>
                </button>

                <button
                  type="button"
                  onClick={handleToggleVirtualCam}
                  className={`flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-xs font-semibold transition-colors ${
                    vcamEnabled
                      ? 'border-[#A7D7C5]/40 bg-[#A7D7C5]/15 text-[#A7D7C5]'
                      : 'border-white/[0.08] bg-[#282328] text-[#A99FA6]'
                  }`}
                >
                  {vcamEnabled ? (
                    <Video className="h-3.5 w-3.5" />
                  ) : (
                    <VideoOff className="h-3.5 w-3.5" />
                  )}
                  <span>{vcamEnabled ? 'Virtual Cam On' : 'Virtual Cam Off'}</span>
                </button>
              </div>
            </div>

            {/* Live MJPEG Stage */}
            <div className="relative mt-5 flex aspect-video w-full items-center justify-center overflow-hidden rounded-[20px] border border-white/[0.08] bg-[#141214]">
              {isStreaming ? (
                <>
                  <img
                    src={`/api/webcam/stream?t=${streamEpoch}`}
                    alt="Live phone webcam preview"
                    className="h-full w-full object-contain"
                  />
                  {webcamStatus && webcamStatus.width > 0 && (
                    <div className="absolute bottom-3 left-3 rounded-full border border-white/[0.10] bg-[#141214]/80 px-3 py-1 text-[11px] font-semibold text-[#F7F3EE] backdrop-blur-sm tabular-nums">
                      {webcamStatus.width}×{webcamStatus.height}
                    </div>
                  )}
                </>
              ) : (
                <div className="flex max-w-sm flex-col items-center px-6 text-center">
                  <div className="mb-3 flex h-14 w-14 items-center justify-center rounded-full border border-white/[0.08] bg-[#1E1B1E]">
                    <Radio className="h-6 w-6 text-[#C8B6FF]" />
                  </div>
                  <p className="text-sm font-bold text-[#F7F3EE]">
                    {mobileCount > 0
                      ? 'Phone linked — awaiting camera stream'
                      : 'Connect your phone to stream webcam video'}
                  </p>
                  <p className="mt-1.5 text-xs leading-relaxed text-[#A99FA6]">
                    Open Teleprompter or Interview Mode on your phone and enable{' '}
                    <span className="font-semibold text-[#F7F3EE]">PC Cam</span>. Your phone mic
                    stays dedicated to voice tracking.
                  </p>
                </div>
              )}
            </div>
          </div>

          {/* Non-blocking Virtual Camera Status Banner */}
          <div
            className={`mt-4 flex flex-wrap items-center justify-between gap-2 rounded-[16px] border px-4 py-2.5 text-xs ${
              vcamActive
                ? 'border-[#A7D7C5]/35 bg-[#A7D7C5]/10 text-[#F7F3EE]'
                : 'border-white/[0.08] bg-[#141214]/80 text-[#A99FA6]'
            }`}
          >
            <div className="flex items-center gap-2">
              <span
                className={`h-2 w-2 rounded-full ${
                  vcamActive ? 'bg-[#A7D7C5]' : 'bg-[#F7B28B]'
                }`}
              />
              <span className="font-medium">
                {webcamStatus?.virtual_cam_status ??
                  'Standby — stream phone video to initialize OBS Virtual Camera'}
              </span>
            </div>
            <span className="text-[11px] text-[#A99FA6]">Zoom · Meet · Teams · OBS</span>
          </div>
        </section>
      </div>

      {/* MINIMAL QUICK BAR: Loopback Audio + Copilot Monitor + Settings + Background Status */}
      <section className="cuevo-card flex flex-wrap items-center justify-between gap-3 px-5 py-3.5">
        <div className="flex flex-wrap items-center gap-3">
          <button
            type="button"
            onClick={onToggleListen}
            className={`flex items-center gap-2 rounded-full px-4 py-2 text-xs font-bold transition-colors ${
              listening
                ? 'border border-[#A7D7C5]/40 bg-[#A7D7C5]/15 text-[#A7D7C5]'
                : 'bg-[#F7B28B] text-[#1A1412]'
            }`}
          >
            {listening ? <Mic className="h-3.5 w-3.5" /> : <MicOff className="h-3.5 w-3.5" />}
            <span>{listening ? 'Loopback Listening' : 'Start Loopback Audio'}</span>
          </button>

          {listening && (
            <div className="flex items-center gap-2">
              <div className="h-1.5 w-24 overflow-hidden rounded-full bg-white/[0.08]">
                <div
                  className="h-full rounded-full bg-[#A7D7C5] transition-all duration-100"
                  style={{ width: `${Math.min(100, Math.round(audioLevel * 100))}%` }}
                />
              </div>
              <span className="text-[11px] font-semibold tabular-nums text-[#A99FA6]">
                {Math.round(audioLevel * 100)}%
              </span>
            </div>
          )}

          <span className="text-xs text-[#A99FA6]">
            Runs in system tray when minimized or closed
          </span>
        </div>

        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={onOpenCopilotMonitor}
            className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2 text-xs font-semibold text-[#F7F3EE] hover:border-[#F7B28B]/40"
          >
            <Sparkles className="h-3.5 w-3.5 text-[#F7B28B]" />
            <span>Copilot Monitor</span>
          </button>
          <button
            type="button"
            onClick={onOpenSettings}
            className="flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#282328] px-3.5 py-2 text-xs font-semibold text-[#F7F3EE] hover:border-[#F7B28B]/40"
          >
            <Settings2 className="h-3.5 w-3.5 text-[#A99FA6]" />
            <span>Audio & Settings</span>
          </button>
        </div>
      </section>
    </div>
  );
}
