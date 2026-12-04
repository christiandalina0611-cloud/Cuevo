import { useEffect, useState } from 'react';
import { RefreshCw, Smartphone, Wifi, X } from 'lucide-react';
import { QRCodeSVG } from 'qrcode.react';
import { api } from '../lib/api';
import type { PairingInfo } from '../types';

interface PairingModalProps {
  open: boolean;
  mobileCount: number;
  onClose: () => void;
}

export function PairingModal({ open, mobileCount, onClose }: PairingModalProps) {
  const [info, setInfo] = useState<PairingInfo | null>(null);
  const [rotating, setRotating] = useState(false);

  const load = async () => {
    const data = await api.getPairing();
    setInfo(data);
  };

  useEffect(() => {
    if (open) {
      load().catch(() => {});
    }
  }, [open]);

  if (!open) return null;

  const handleSelectAdapter = async (ip: string) => {
    try {
      const next = await api.setPairingHost(ip);
      setInfo(next);
    } catch {
      // ignore adapter error
    }
  };

  const handleRotate = async () => {
    setRotating(true);
    try {
      const next = await api.rotatePin();
      setInfo(next);
    } finally {
      setRotating(false);
    }
  };

  const adapters = info?.adapters ?? [];

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/65 p-4 backdrop-blur-sm">
      <div className="w-full max-w-md rounded-[24px] border border-white/[0.08] bg-[#1E1B1E] p-6">
        <div className="flex items-start justify-between gap-3">
          <div className="flex items-center gap-2.5">
            <div className="flex h-10 w-10 items-center justify-center rounded-2xl border border-[#F7B28B]/30 bg-[#F7B28B]/15">
              <Smartphone className="h-5 w-5 text-[#F7B28B]" />
            </div>
            <div>
              <h2 className="text-lg font-bold text-[#F7F3EE]">Pair Mobile Teleprompter</h2>
              <p className="text-xs text-[#A99FA6]">
                Scan in Cuevo Mobile → Pair PC on the same Wi-Fi
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="flex h-8 w-8 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="mt-5 flex flex-col items-center">
          <div className="rounded-[20px] bg-[#F7F3EE] p-4">
            {info ? (
              <QRCodeSVG
                value={info.qr_payload}
                size={188}
                bgColor="#F7F3EE"
                fgColor="#141214"
                level="M"
              />
            ) : (
              <div className="h-[188px] w-[188px] animate-pulse rounded-xl bg-black/10" />
            )}
          </div>

          <div className="mt-5 w-full space-y-3 rounded-[18px] border border-white/[0.08] bg-[#141214] p-4">
            <div>
              <div className="mb-1.5 flex items-center justify-between text-xs text-[#A99FA6]">
                <span className="flex items-center gap-1.5">
                  <Wifi className="h-3.5 w-3.5 text-[#F7B28B]" />
                  Local LAN Address
                </span>
                <span className="font-mono font-semibold text-[#F7F3EE]">
                  {info ? `${info.host}:${info.port}` : '...'}
                </span>
              </div>
              {adapters.length > 0 && (
                <select
                  value={info?.host ?? ''}
                  onChange={(e) => handleSelectAdapter(e.target.value)}
                  aria-label="Select LAN IP adapter"
                  className="cuevo-input py-1.5 text-xs font-mono"
                >
                  {adapters.map((a) => (
                    <option key={a.ip} value={a.ip}>
                      {a.ip} — {a.name}
                      {a.is_virtual ? ' (Virtual)' : a.is_default_route ? ' (Primary)' : ''}
                    </option>
                  ))}
                </select>
              )}
            </div>

            <div className="flex items-center justify-between border-t border-white/[0.06] pt-2.5">
              <span className="text-xs text-[#A99FA6]">4-Digit Pairing PIN</span>
              <div className="flex items-center gap-2.5">
                <span className="font-mono text-2xl font-extrabold tracking-[0.22em] text-[#F7B28B] tabular-nums">
                  {info?.pin ?? '----'}
                </span>
                <button
                  type="button"
                  onClick={handleRotate}
                  disabled={rotating}
                  title="Rotate PIN"
                  className="flex h-8 w-8 items-center justify-center rounded-full border border-white/[0.08] bg-[#282328] text-[#A99FA6] hover:text-[#F7F3EE]"
                >
                  <RefreshCw className={`h-3.5 w-3.5 ${rotating ? 'animate-spin' : ''}`} />
                </button>
              </div>
            </div>
          </div>

          <div className="mt-4 flex w-full items-center justify-between rounded-full border border-white/[0.08] bg-[#282328] px-4 py-2 text-xs">
            <span className="flex items-center gap-2 font-semibold text-[#F7F3EE]">
              <span
                className={`h-2 w-2 rounded-full ${
                  mobileCount > 0 ? 'bg-[#A7D7C5]' : 'bg-[#F7B28B]'
                }`}
              />
              {mobileCount > 0
                ? `${mobileCount} mobile device connected`
                : 'Waiting for mobile connection...'}
            </span>
            <button
              type="button"
              onClick={onClose}
              className="font-bold text-[#F7B28B]"
            >
              Done
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
