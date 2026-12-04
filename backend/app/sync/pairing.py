from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import secrets
import socket
import threading
from typing import Optional


def detect_lan_ip() -> str:
    """Detect primary local LAN IPv4 address without sending network packets."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
    except Exception:
        pass
    try:
        host_ip = socket.gethostbyname(socket.gethostname())
        if host_ip:
            return host_ip
    except Exception:
        pass
    return "127.0.0.1"


class PairingManager:
    """Manages rotating 4-digit PINs and trusted mobile device tokens."""

    def __init__(self, port: int = 8765, ttl_minutes: int = 15) -> None:
        self.port = port
        self.ttl = timedelta(minutes=ttl_minutes)
        self._lock = threading.RLock()
        self._pin = self._new_pin()
        self._expires_at = datetime.now(timezone.utc) + self.ttl
        self._device_tokens: set[str] = set()

    @staticmethod
    def _new_pin() -> str:
        return f"{secrets.randbelow(10000):04d}"

    def _ensure_valid_pin(self) -> None:
        if datetime.now(timezone.utc) >= self._expires_at:
            self._pin = self._new_pin()
            self._expires_at = datetime.now(timezone.utc) + self.ttl

    def rotate_pin(self) -> dict:
        with self._lock:
            self._pin = self._new_pin()
            self._expires_at = datetime.now(timezone.utc) + self.ttl
            return self.get_pairing_info()

    def verify_and_issue_token(
        self, pin: Optional[str] = None, token: Optional[str] = None
    ) -> Optional[str]:
        with self._lock:
            self._ensure_valid_pin()
            if token and token in self._device_tokens:
                return token
            if pin and secrets.compare_digest(pin.strip(), self._pin):
                new_token = secrets.token_urlsafe(24)
                self._device_tokens.add(new_token)
                return new_token
            return None

    def get_pairing_info(self, port_override: Optional[int] = None) -> dict:
        with self._lock:
            self._ensure_valid_pin()
            host = detect_lan_ip()
            port = port_override or self.port
            ws_url = f"ws://{host}:{port}/ws/mobile?pin={self._pin}"
            qr_payload = json.dumps(
                {
                    "app": "cuevo",
                    "v": 1,
                    "host": host,
                    "port": port,
                    "pin": self._pin,
                }
            )
            return {
                "host": host,
                "port": port,
                "pin": self._pin,
                "expires_at": self._expires_at.isoformat(),
                "ws_url": ws_url,
                "qr_payload": qr_payload,
            }
