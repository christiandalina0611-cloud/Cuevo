from __future__ import annotations

import logging
import os
from pathlib import Path
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import webbrowser

# Ensure frozen PyInstaller app imports `app.*` cleanly when run from anywhere.
if not getattr(sys, "frozen", False):
    _BACKEND_DIR = Path(__file__).resolve().parent
    if str(_BACKEND_DIR) not in sys.path:
        sys.path.insert(0, str(_BACKEND_DIR))

import uvicorn

from app.config import get_data_dir, get_icon_path
from app.main import create_app


def _setup_logging() -> Path:
    data_dir = get_data_dir()
    data_dir.mkdir(parents=True, exist_ok=True)
    log_path = data_dir / "cuevo.log"

    # PyInstaller --noconsole on Windows sets sys.stdout/stderr to None, which causes
    # uvicorn's default formatter (.isatty()) to raise AttributeError unless redirected.
    if sys.stdout is None:
        sys.stdout = open(log_path, "a", encoding="utf-8")
    if sys.stderr is None:
        sys.stderr = sys.stdout

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        handlers=[logging.FileHandler(log_path, encoding="utf-8")],
    )
    return log_path


def _health_check(port: int) -> bool:
    try:
        with urllib.request.urlopen(
            f"http://127.0.0.1:{port}/api/health", timeout=1.0
        ) as resp:
            if resp.status == 200:
                body = resp.read().decode("utf-8", errors="ignore")
                return '"service":"cuevo"' in body or '"cuevo"' in body
    except Exception:
        return False
    return False


def _find_chromium_app_browser() -> str | None:
    if sys.platform == "win32":
        candidates = [
            Path(os.getenv("PROGRAMFILES(X86)", "")) / "Microsoft" / "Edge" / "Application" / "msedge.exe",
            Path(os.getenv("PROGRAMFILES", "")) / "Microsoft" / "Edge" / "Application" / "msedge.exe",
            Path(os.getenv("LOCALAPPDATA", "")) / "Microsoft" / "Edge" / "Application" / "msedge.exe",
            Path(os.getenv("PROGRAMFILES", "")) / "Google" / "Chrome" / "Application" / "chrome.exe",
            Path(os.getenv("PROGRAMFILES(X86)", "")) / "Google" / "Chrome" / "Application" / "chrome.exe",
            Path(os.getenv("LOCALAPPDATA", "")) / "Google" / "Chrome" / "Application" / "chrome.exe",
        ]
        for path in candidates:
            if str(path) and path.exists():
                return str(path)

    for exe in ("msedge", "microsoft-edge", "google-chrome", "chromium"):
        found = shutil.which(exe)
        if found:
            return found
    return None


def _open_app_window(url: str) -> None:
    browser = _find_chromium_app_browser()
    if browser:
        try:
            subprocess.Popen(
                [browser, f"--app={url}"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            return
        except Exception as exc:
            logging.warning("Failed launching standalone app window: %s", exc)
    webbrowser.open(url)


def main() -> None:
    _setup_logging()
    port = int(os.getenv("CUEVO_PORT", "8765"))
    local_url = f"http://127.0.0.1:{port}"

    # If Cuevo is already running in the tray, focus/open a window and exit.
    if _health_check(port):
        _open_app_window(local_url)
        return

    fastapi_app = create_app()
    config = uvicorn.Config(
        fastapi_app,
        host=os.getenv("CUEVO_HOST", "0.0.0.0"),
        port=port,
        log_config=None,
        access_log=False,
    )
    server = uvicorn.Server(config)

    server_thread = threading.Thread(target=server.run, daemon=True, name="cuevo-uvicorn")
    server_thread.start()

    ready = False
    for _ in range(60):
        if _health_check(port):
            ready = True
            break
        if not server_thread.is_alive():
            break
        time.sleep(0.25)

    if ready:
        _open_app_window(local_url)
    else:
        logging.error("Cuevo server failed to become healthy on port %d", port)
        return

    try:
        from PIL import Image
        import pystray

        icon_path = get_icon_path()
        if icon_path.exists():
            tray_img = Image.open(icon_path).convert("RGBA")
        else:
            tray_img = Image.new("RGBA", (64, 64), (247, 178, 139, 255))

        def on_open(icon, item):
            _open_app_window(local_url)

        def on_open_browser(icon, item):
            webbrowser.open(local_url)

        def on_quit(icon, item):
            server.should_exit = True
            icon.stop()

        tray = pystray.Icon(
            "cuevo",
            tray_img,
            "Cuevo — AI Interview Copilot",
            menu=pystray.Menu(
                pystray.MenuItem("Open Cuevo", on_open, default=True),
                pystray.MenuItem("Open in Browser", on_open_browser),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Quit Cuevo", on_quit),
            ),
        )
        tray.run()
    except Exception as exc:
        logging.info("System tray unavailable (%s); waiting on server thread.", exc)
        server_thread.join()


if __name__ == "__main__":
    main()
