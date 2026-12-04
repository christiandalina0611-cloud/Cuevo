from __future__ import annotations

from datetime import datetime, timedelta, timezone
import ipaddress
import json
from pathlib import Path
import secrets
import socket
import threading
from typing import Any, Optional

_VIRTUAL_ADAPTER_KEYWORDS = (
    "wsl",
    "hyper-v",
    "vethernet",
    "virtualbox",
    "vbox",
    "vmware",
    "docker",
    "br-",
    "veth",
    "virbr",
    "tailscale",
    "zerotier",
    "wireguard",
    "wg",
    "tun",
    "tap",
    "vpn",
    "nordlynx",
    "proton",
    "hamachi",
    "radmin",
    "loopback",
    "npcap",
    "bluetooth",
    "teredo",
    "utun",
    "awdl",
    "llw",
    "bridge",
)

_PREFERRED_LAN_KEYWORDS = ("wi-fi", "wifi", "wlan", "ethernet", "en0", "eth")


def is_virtual_adapter(name: str, ip: str) -> bool:
    """Return True if adapter name or IPv4 CIDR belongs to a virtual/VPN interface."""
    lower_name = (name or "").lower()
    if any(keyword in lower_name for keyword in _VIRTUAL_ADAPTER_KEYWORDS):
        return True
    try:
        addr = ipaddress.IPv4Address(ip)
        # CGNAT (100.64.0.0/10, commonly Tailscale)
        if addr in ipaddress.IPv4Network("100.64.0.0/10"):
            return True
        # VirtualBox default Host-Only subnet
        if addr in ipaddress.IPv4Network("192.168.56.0/24"):
            return True
    except Exception:
        return True
    return False


def _is_private_lan_ip(ip: str) -> bool:
    try:
        addr = ipaddress.IPv4Address(ip)
        return (
            addr.is_private
            and not addr.is_loopback
            and not addr.is_link_local
            and ip != "0.0.0.0"
        )
    except Exception:
        return False


def _is_usable_ipv4(ip: str) -> bool:
    try:
        addr = ipaddress.IPv4Address(ip)
        return (
            not addr.is_loopback
            and not addr.is_link_local
            and not addr.is_multicast
            and not addr.is_unspecified
        )
    except Exception:
        return False


def _probe_default_route_ip() -> Optional[str]:
    """Detect primary outbound IPv4 address without transmitting packets."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            ip = s.getsockname()[0]
            if ip and _is_usable_ipv4(ip):
                return ip
    except Exception:
        pass
    return None


def _rank_adapter(item: dict[str, Any]) -> tuple[int, int, str]:
    name_lower = str(item.get("name", "")).lower()
    ip = str(item.get("ip", ""))
    is_virtual = bool(item.get("is_virtual", False))
    is_default = bool(item.get("is_default_route", False))
    is_lan = _is_private_lan_ip(ip)
    prefers_nic = 0 if any(k in name_lower for k in _PREFERRED_LAN_KEYWORDS) else 1

    if not is_virtual and is_default:
        tier = 0
    elif not is_virtual and is_lan:
        tier = 1
    elif not is_virtual:
        tier = 2
    elif is_default:
        tier = 3
    else:
        tier = 4

    return (tier, prefers_nic, ip)


def list_lan_ipv4_adapters() -> list[dict[str, Any]]:
    """Enumerate usable local IPv4 adapters ranked with physical LAN first."""
    default_ip = _probe_default_route_ip()
    by_ip: dict[str, dict[str, Any]] = {}

    try:
        import psutil

        if_addrs = psutil.net_if_addrs()
        try:
            if_stats = psutil.net_if_stats()
        except Exception:
            if_stats = {}

        for if_name, addrs in if_addrs.items():
            stat = if_stats.get(if_name)
            if stat is not None and not stat.isup:
                continue
            for addr in addrs:
                if addr.family != socket.AF_INET:
                    continue
                ip = (addr.address or "").split("%")[0].strip()
                if not _is_usable_ipv4(ip):
                    continue
                virtual = is_virtual_adapter(if_name, ip)
                candidate = {
                    "ip": ip,
                    "name": if_name,
                    "is_virtual": virtual,
                    "is_default_route": (ip == default_ip),
                }
                existing = by_ip.get(ip)
                if existing is None or (existing["is_virtual"] and not virtual):
                    by_ip[ip] = candidate
    except Exception:
        pass

    if default_ip and default_ip not in by_ip:
        by_ip[default_ip] = {
            "ip": default_ip,
            "name": "Primary Network",
            "is_virtual": is_virtual_adapter("Primary Network", default_ip),
            "is_default_route": True,
        }

    if not by_ip:
        try:
            hostname = socket.gethostname()
            for info in socket.getaddrinfo(hostname, None, socket.AF_INET):
                ip = info[4][0]
                if _is_usable_ipv4(ip) and ip not in by_ip:
                    by_ip[ip] = {
                        "ip": ip,
                        "name": "Host Interface",
                        "is_virtual": is_virtual_adapter("Host Interface", ip),
                        "is_default_route": (ip == default_ip),
                    }
        except Exception:
            pass

    adapters = list(by_ip.values())
    adapters.sort(key=_rank_adapter)
    return adapters


def detect_lan_ip() -> str:
    """Detect best physical local LAN IPv4 address without sending packets."""
    adapters = list_lan_ipv4_adapters()
    if adapters:
        return str(adapters[0]["ip"])
    default_ip = _probe_default_route_ip()
    if default_ip:
        return default_ip
    try:
        host_ip = socket.gethostbyname(socket.gethostname())
        if host_ip:
            return host_ip
    except Exception:
        pass
    return "127.0.0.1"


class PairingManager:
    """Manages rotating 4-digit PINs and persistent trusted mobile device tokens."""

    def __init__(
        self,
        port: int = 8765,
        ttl_minutes: int = 15,
        data_dir: Optional[Path] = None,
    ) -> None:
        self.port = port
        self.ttl = timedelta(minutes=ttl_minutes)
        self._lock = threading.RLock()
        self._pin = self._new_pin()
        self._expires_at = datetime.now(timezone.utc) + self.ttl
        self._tokens_path: Optional[Path] = (
            (data_dir / "trusted_devices.json") if data_dir is not None else None
        )
        self._device_tokens: set[str] = self._load_tokens()
        self._preferred_host: Optional[str] = None

    def _load_tokens(self) -> set[str]:
        if self._tokens_path is None or not self._tokens_path.exists():
            return set()
        try:
            raw = json.loads(self._tokens_path.read_text(encoding="utf-8"))
            tokens = raw.get("device_tokens", []) if isinstance(raw, dict) else []
            return {str(t).strip() for t in tokens if str(t).strip()}
        except Exception:
            return set()

    def _save_tokens(self) -> None:
        if self._tokens_path is None:
            return
        try:
            self._tokens_path.parent.mkdir(parents=True, exist_ok=True)
            self._tokens_path.write_text(
                json.dumps({"device_tokens": sorted(self._device_tokens)}, indent=2),
                encoding="utf-8",
            )
        except Exception:
            pass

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

    def set_preferred_host(self, host: Optional[str]) -> dict:
        with self._lock:
            clean = (host or "").strip()
            self._preferred_host = clean or None
            return self.get_pairing_info(host_override=self._preferred_host)

    def verify_credentials(
        self, pin: Optional[str] = None, token: Optional[str] = None
    ) -> tuple[bool, str]:
        with self._lock:
            self._ensure_valid_pin()
            if token and token.strip() in self._device_tokens:
                return True, "Trusted device token verified"
            if pin and secrets.compare_digest(pin.strip(), self._pin):
                return True, "Pairing PIN verified"
            return False, "Invalid or expired pairing PIN"

    def verify_and_issue_token(
        self, pin: Optional[str] = None, token: Optional[str] = None
    ) -> Optional[str]:
        with self._lock:
            self._ensure_valid_pin()
            if token and token.strip() in self._device_tokens:
                return token.strip()
            if pin and secrets.compare_digest(pin.strip(), self._pin):
                new_token = secrets.token_urlsafe(24)
                self._device_tokens.add(new_token)
                self._save_tokens()
                return new_token
            return None

    def get_pairing_info(
        self,
        port_override: Optional[int] = None,
        host_override: Optional[str] = None,
    ) -> dict:
        with self._lock:
            self._ensure_valid_pin()
            adapters = list_lan_ipv4_adapters()
            valid_ips = {a["ip"] for a in adapters}

            chosen_host = (host_override or "").strip()
            if not chosen_host:
                if self._preferred_host and (
                    not valid_ips or self._preferred_host in valid_ips
                ):
                    chosen_host = self._preferred_host
                elif adapters:
                    chosen_host = str(adapters[0]["ip"])
                else:
                    chosen_host = detect_lan_ip()

            port = port_override or self.port
            ws_url = f"ws://{chosen_host}:{port}/ws/mobile?pin={self._pin}"
            qr_payload = json.dumps(
                {
                    "app": "cuevo",
                    "v": 1,
                    "host": chosen_host,
                    "port": port,
                    "pin": self._pin,
                }
            )
            return {
                "host": chosen_host,
                "port": port,
                "pin": self._pin,
                "expires_at": self._expires_at.isoformat(),
                "ws_url": ws_url,
                "qr_payload": qr_payload,
                "adapters": adapters,
            }
