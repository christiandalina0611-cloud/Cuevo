from __future__ import annotations

import asyncio
from typing import Any

from fastapi import WebSocket


class SyncHub:
    """Thread/async-safe WebSocket hub fanning out updates to desktop and mobile clients."""

    def __init__(self) -> None:
        self._lock = asyncio.Lock()
        self._desktop_clients: set[WebSocket] = set()
        self._mobile_clients: set[WebSocket] = set()

    async def register_desktop(self, ws: WebSocket) -> None:
        async with self._lock:
            self._desktop_clients.add(ws)

    async def unregister_desktop(self, ws: WebSocket) -> None:
        async with self._lock:
            self._desktop_clients.discard(ws)

    async def register_mobile(self, ws: WebSocket) -> None:
        async with self._lock:
            self._mobile_clients.add(ws)

    async def unregister_mobile(self, ws: WebSocket) -> None:
        async with self._lock:
            self._mobile_clients.discard(ws)

    @property
    def desktop_count(self) -> int:
        return len(self._desktop_clients)

    @property
    def mobile_count(self) -> int:
        return len(self._mobile_clients)

    async def broadcast_desktop(self, payload: dict[str, Any]) -> None:
        async with self._lock:
            targets = list(self._desktop_clients)
        stale: list[WebSocket] = []
        for ws in targets:
            try:
                await ws.send_json(payload)
            except Exception:
                stale.append(ws)
        if stale:
            async with self._lock:
                for ws in stale:
                    self._desktop_clients.discard(ws)

    async def broadcast_mobile(self, payload: dict[str, Any]) -> None:
        async with self._lock:
            targets = list(self._mobile_clients)
        stale: list[WebSocket] = []
        for ws in targets:
            try:
                await ws.send_json(payload)
            except Exception:
                stale.append(ws)
        if stale:
            async with self._lock:
                for ws in stale:
                    self._mobile_clients.discard(ws)

    async def broadcast_all(self, payload: dict[str, Any]) -> None:
        await asyncio.gather(
            self.broadcast_desktop(payload),
            self.broadcast_mobile(payload),
        )
