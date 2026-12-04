# -*- mode: python ; coding: utf-8 -*-
from pathlib import Path
from PyInstaller.utils.hooks import (
    collect_data_files,
    collect_dynamic_libs,
    collect_submodules,
)

REPO_ROOT = Path(SPECPATH).resolve().parent.parent
BACKEND_DIR = REPO_ROOT / "backend"
DESKTOP_DIST = REPO_ROOT / "desktop" / "dist"
ICON_PATH = REPO_ROOT / "assets" / "icons" / "cuevo.ico"

if not DESKTOP_DIST.exists():
    raise SystemExit(f"desktop/dist not found at {DESKTOP_DIST}. Run npm run build in desktop/ first.")

datas = [
    (str(DESKTOP_DIST), "desktop_dist"),
    (str(ICON_PATH), "."),
]
# Include faster-whisper Silero VAD ONNX asset & certifi CA bundle (never Whisper model weights)
datas += collect_data_files("faster_whisper")
datas += collect_data_files("certifi")

binaries = []
for pkg in ("ctranslate2", "onnxruntime", "av", "pyvirtualcam"):
    try:
        binaries += collect_dynamic_libs(pkg)
    except Exception:
        pass

hiddenimports = (
    collect_submodules("app")
    + collect_submodules("uvicorn")
    + collect_submodules("pystray")
    + [
        "fastapi",
        "starlette",
        "websockets",
        "pydantic",
        "pydantic_settings",
        "dotenv",
        "multipart",
        "pyaudiowpatch",
        "faster_whisper",
        "ctranslate2",
        "tokenizers",
        "huggingface_hub",
        "pynput",
        "pynput.keyboard._win32",
        "pynput.mouse._win32",
        "google.genai",
        "openai",
        "pypdf",
        "psutil",
        "pyvirtualcam",
        "qrcode",
        "PIL",
        "PIL.Image",
        "PIL.ImageOps",
        "PIL._tkinter_finder",
    ]
)

a = Analysis(
    [str(BACKEND_DIR / "launcher.py")],
    pathex=[str(BACKEND_DIR)],
    binaries=binaries,
    datas=datas,
    hiddenimports=hiddenimports,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=["tkinter", "matplotlib", "scipy", "pandas"],
    noarchive=False,
)
pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name="Cuevo",
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=False,
    disable_windowed_traceback=False,
    argv_emulation=False,
    icon=str(ICON_PATH),
)

coll = COLLECT(
    exe,
    a.binaries,
    a.datas,
    strip=False,
    upx=False,
    upx_exclude=[],
    name="Cuevo",
)
