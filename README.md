# Cuevo — AI Interview Copilot & Voice-Tracking Mobile Teleprompter

**Cuevo** combines a PC AI Interview Copilot (`backend/` + `desktop/`) with your **VoicePrompter** Flutter mobile teleprompter (`mobile/`), preserving the exact Warm Indie Studio dark aesthetic and smooth voice-scrolling engine across PC and phone.

## Architecture

- **`backend/`** — Python 3.11+ FastAPI service:
  - **`app/audio/`** — System loopback audio capture (`pyaudiowpatch` WASAPI loopback on Windows so you can wear headphones with zero mic bleed; `sounddevice` input fallback for macOS BlackHole/Loopback) + RMS Energy VAD.
  - **`app/stt/`** — Pluggable Speech-to-Text: local `faster-whisper` (auto CUDA / CPU `int8` + VAD chunking) or optional cloud `Deepgram` streaming WebSocket.
  - **`app/llm/`** — Streaming answers via Google Gemini (`google-genai`, defaulting to `gemini-2.5-flash`, editable in Settings) or OpenAI-compatible APIs. Supports **Cue Cards** (default) and **Natural Flow**, plus **Technical**, **Behavioral / STAR**, **Concise Executive**, and **Conversational** tones.
  - **`app/hotkeys/`** — Global desktop hotkeys (`pynput`) that stay active even when Zoom, Meet, or Teams is focused.
  - **`app/sync/`** — Local LAN pairing (`/api/pairing` with QR payload + rotating 4-digit PIN) and real-time WebSocket hub (`/ws/desktop`, `/ws/mobile`).
  - **`app/storage/`** — Local SQLite WAL persistence (`backend/data/cuevo.db`, gitignored) for Resume/JD Context Profiles, Session History, and Studio Scripts.
  - **`webcam/`** — Reserved placeholder for Phase 2 (WebRTC Phone-to-OBS Virtual Camera).
- **`desktop/`** — React + TypeScript + Vite + Tailwind CSS hub matching `VoicePrompter`'s exact dark aesthetic (`#141214` canvas, `#1E1B1E` surfaces, `#F7B28B` peach accents, `#A7D7C5` mint live status dots).
- **`mobile/`** — Imported `VoicePrompter` Flutter app upgraded with **Pair with PC** (QR scan or manual IP + PIN), streaming updates directly into `TeleprompterOverlay` + `VoiceScrollEngine` without resetting scroll position, **OLED Pure Black (`#000000`)** low-glare mode, and **Lens-Align Zone** (`Left` / `Center` / `Right` + adjustable width).

---

## Quick Start (Local)

### 1. Windows Installer (`Cuevo-Setup.exe`) — Zero Setup Required
Download **`Cuevo-Windows-Setup-EXE`** from [GitHub Actions](https://github.com/christiandalina0611-cloud/Cuevo/actions) and run `Cuevo-Setup.exe`.
- No Python or Node.js required.
- Opens Cuevo as a standalone desktop window with a system tray icon (`Open Cuevo` / `Quit Cuevo`).
- Stores settings, SQLite history, and downloaded Whisper models safely in `%LOCALAPPDATA%\Cuevo`.

### 2. Windows From Source (`start_cuevo.bat`)
Double-click `start_cuevo.bat` (or run from Command Prompt):
```bat
start_cuevo.bat
```
It creates `backend/.venv`, installs Windows loopback & Whisper dependencies (`backend/requirements-windows.txt`), builds `desktop/dist` if needed, starts the FastAPI hub on port `8765`, and opens `http://localhost:8765`.

### 3. macOS / Linux
Install [BlackHole 2ch](https://existential.audio/blackhole/) on macOS if you want headphone-safe system loopback audio, then run:
```bash
./start_cuevo.sh
```

### 4. Development Mode (Two Terminals)
**Terminal 1 — Backend:**
```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate   # Windows: .venv\Scripts\activate
pip install -r requirements.txt  # or requirements-windows.txt / requirements-macos.txt
cp .env.example .env             # add GEMINI_API_KEY / OPENAI_API_KEY / DEEPGRAM_API_KEY
uvicorn app.main:app --host 0.0.0.0 --port 8765 --reload
```

**Terminal 2 — Desktop UI:**
```bash
cd desktop
npm install
npm run dev
```
Open `http://localhost:5173`.

---

## Global Hotkeys (Interview Mode)

| Hotkey | Action |
|---|---|
| `Ctrl + Shift + Space` | Generate answer from recent interviewer speech |
| `Ctrl + Shift + S` | Condense current answer into 3 ultra-short cues |
| `Ctrl + Shift + E` | Expand current answer with concrete detail / metric |
| `Ctrl + Shift + R` | Pause/Resume loopback listening (or Clear Prompt in Settings) |

---

## Pairing Mobile Teleprompter

1. Ensure your PC and phone are on the same Wi-Fi network (allow port `8765` through Windows Firewall on private LAN if prompted).
2. Click **Pair Phone** in Cuevo Desktop to display the QR code, LAN IP, and 4-digit PIN.
3. Open Cuevo (`VoicePrompter`) on your phone → tap **Pair PC** → scan the QR code (or enter IP + PIN).
4. Tap **Live Mode** (or open any Studio script) to stream live AI answers or pushed scripts directly into the voice-tracking teleprompter.
5. Tap the **OLED** toolbar pill or open **Tune** to enable **OLED Pure Black (`#000000`)** and adjust **Lens Zone** (`Left` / `Center` / `Right`), **Width** (`55%–100%`), or optional **Backdrop** opacity (`0%` clear by default).

---

## Automated Release Artifacts (GitHub Actions)

GitHub Actions (`.github/workflows/build.yml`) runs on every push to `main` and uploads:
- `Cuevo-Windows-Setup-EXE` (`Cuevo-Setup.exe`)
- `Cuevo-Android-APK` (`app-release.apk`)
- `Cuevo-iOS-Unsigned-IPA` (`Cuevo-unsigned.ipa`)
