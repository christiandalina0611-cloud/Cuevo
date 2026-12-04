from __future__ import annotations

import asyncio
import logging
import os
import platform
from typing import Callable, Coroutine, Any, Optional

logger = logging.getLogger(__name__)


class HotkeyManager:
    """Global desktop hotkeys via pynput (gracefully degrades on headless servers/CI)."""

    def __init__(self) -> None:
        self._listener = None
        self._available = False
        self._reason = "Not started"

    @property
    def available(self) -> bool:
        return self._available

    @property
    def reason(self) -> str:
        return self._reason

    def start(
        self,
        loop: asyncio.AbstractEventLoop,
        on_generate: Callable[[], Coroutine[Any, Any, None]],
        on_condense: Callable[[], Coroutine[Any, Any, None]],
        on_expand: Callable[[], Coroutine[Any, Any, None]],
        on_r_action: Callable[[], Coroutine[Any, Any, None]],
    ) -> None:
        if platform.system() == "Linux" and not (
            os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")
        ):
            self._available = False
            self._reason = "Headless environment (no display server); use UI buttons."
            return

        try:
            from pynput import keyboard
        except Exception as exc:
            self._available = False
            self._reason = f"pynput unavailable: {exc}"
            return

        def dispatch(coro_fn: Callable[[], Coroutine[Any, Any, None]]) -> None:
            if not loop.is_closed():
                loop.call_soon_threadsafe(lambda: asyncio.create_task(coro_fn()))

        try:
            hotkeys = keyboard.GlobalHotKeys(
                {
                    "<ctrl>+<shift>+<space>": lambda: dispatch(on_generate),
                    "<ctrl>+<shift>+s": lambda: dispatch(on_condense),
                    "<ctrl>+<shift>+e": lambda: dispatch(on_expand),
                    "<ctrl>+<shift>+r": lambda: dispatch(on_r_action),
                }
            )
            hotkeys.start()
            self._listener = hotkeys
            self._available = True
            self._reason = "Active (Ctrl+Shift+Space / S / E / R)"
        except Exception as exc:
            self._available = False
            self._reason = f"Global hotkeys disabled: {exc}"
            logger.info("Global hotkeys could not start: %s", exc)

    def stop(self) -> None:
        listener = self._listener
        self._listener = None
        if listener is not None:
            try:
                listener.stop()
            except Exception:
                pass
