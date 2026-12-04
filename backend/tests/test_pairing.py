from __future__ import annotations

from pathlib import Path
import socket
from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import CuevoService, create_app
from app.sync import pairing as pairing_mod
from app.sync.pairing import PairingManager, is_virtual_adapter, list_lan_ipv4_adapters


def test_is_virtual_adapter_filters_common_virtual_and_vpn_nics():
    assert is_virtual_adapter("vEthernet (WSL)", "172.24.160.1") is True
    assert is_virtual_adapter("VirtualBox Host-Only Network", "192.168.56.1") is True
    assert is_virtual_adapter("Tailscale", "100.80.12.5") is True
    assert is_virtual_adapter("docker0", "172.17.0.1") is True
    assert is_virtual_adapter("Wi-Fi", "192.168.1.42") is False
    assert is_virtual_adapter("Ethernet", "10.0.0.18") is False


def test_list_lan_adapters_prefers_physical_wifi_over_virtual(monkeypatch):
    fake_addrs = {
        "vEthernet (WSL)": [
            SimpleNamespace(family=socket.AF_INET, address="172.29.112.1")
        ],
        "VirtualBox Host-Only Network": [
            SimpleNamespace(family=socket.AF_INET, address="192.168.56.1")
        ],
        "Tailscale": [
            SimpleNamespace(family=socket.AF_INET, address="100.90.10.2")
        ],
        "Wi-Fi": [
            SimpleNamespace(family=socket.AF_INET, address="192.168.1.55")
        ],
        "Loopback Pseudo-Interface 1": [
            SimpleNamespace(family=socket.AF_INET, address="127.0.0.1")
        ],
    }
    fake_stats = {
        k: SimpleNamespace(isup=True)
        for k in fake_addrs
    }

    import psutil

    monkeypatch.setattr(psutil, "net_if_addrs", lambda: fake_addrs)
    monkeypatch.setattr(psutil, "net_if_stats", lambda: fake_stats)
    monkeypatch.setattr(pairing_mod, "_probe_default_route_ip", lambda: "192.168.1.55")

    adapters = list_lan_ipv4_adapters()
    ips = [a["ip"] for a in adapters]
    assert "127.0.0.1" not in ips
    assert ips[0] == "192.168.1.55"
    assert adapters[0]["is_virtual"] is False
    assert adapters[0]["is_default_route"] is True


def test_pairing_manager_persists_trusted_tokens_and_verify_endpoint(tmp_path: Path):
    manager1 = PairingManager(port=8765, data_dir=tmp_path)
    pin = manager1.get_pairing_info()["pin"]

    token = manager1.verify_and_issue_token(pin=pin)
    assert token is not None
    assert (tmp_path / "trusted_devices.json").exists()

    # Recreating PairingManager loads trusted device token across restarts
    manager2 = PairingManager(port=8765, data_dir=tmp_path)
    ok_token, _ = manager2.verify_credentials(token=token)
    assert ok_token is True
    ok_bad, reason_bad = manager2.verify_credentials(pin="9999" if pin != "9999" else "0000")
    assert ok_bad is False
    assert "Invalid" in reason_bad

    service = CuevoService(data_dir=tmp_path)
    app = create_app(service)
    with TestClient(app) as client:
        info = client.get("/api/pairing").json()
        assert "adapters" in info
        assert isinstance(info["adapters"], list)

        ok_resp = client.post("/api/pairing/verify", json={"pin": info["pin"]})
        assert ok_resp.status_code == 200
        assert ok_resp.json()["ok"] is True

        wrong_pin = "0000" if info["pin"] != "0000" else "9999"
        bad_resp = client.post("/api/pairing/verify", json={"pin": wrong_pin})
        assert bad_resp.status_code == 401

        host_resp = client.post("/api/pairing/host", json={"host": "192.168.1.88"})
        assert host_resp.status_code == 200
        assert host_resp.json()["host"] == "192.168.1.88"
