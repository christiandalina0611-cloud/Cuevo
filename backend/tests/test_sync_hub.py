from __future__ import annotations

import json
from pathlib import Path
from typing import AsyncIterator

from fastapi.testclient import TestClient
import pytest
from starlette.websockets import WebSocketDisconnect

from app.llm.generator import LLMGenerator
from app.main import CuevoService, create_app
from app.models import AppSettings


class FakeLLMGenerator(LLMGenerator):
    def __init__(self, chunks: list[str] | None = None) -> None:
        self.chunks = chunks or ["• **First cue**: built ", "low-latency sync.\n", "• Second cue: shipped to production."]

    async def stream_answer(
        self,
        settings: AppSettings,
        system_prompt: str,
        user_prompt: str,
    ) -> AsyncIterator[str]:
        for ch in self.chunks:
            yield ch


def test_pairing_and_websocket_sync_fanout(tmp_path: Path):
    service = CuevoService(data_dir=tmp_path, llm_generator=FakeLLMGenerator())
    app = create_app(service)

    with TestClient(app) as client:
        pairing = client.get("/api/pairing").json()
        assert len(pairing["pin"]) == 4
        assert pairing["pin"].isdigit()
        assert pairing["port"] == 8765
        qr = json.loads(pairing["qr_payload"])
        assert qr["app"] == "cuevo"
        assert qr["pin"] == pairing["pin"]

        # Reject invalid PIN on /ws/mobile
        with pytest.raises(WebSocketDisconnect) as exc_info:
            with client.websocket_connect("/ws/mobile?pin=9999" if pairing["pin"] != "9999" else "/ws/mobile?pin=0000") as ws:
                ws.receive_json()
        assert exc_info.value.code == 4001

        # Connect desktop + mobile with valid PIN
        with client.websocket_connect("/ws/desktop") as desktop_ws:
            status_msg = desktop_ws.receive_json()
            assert status_msg["type"] == "status"
            _ = desktop_ws.receive_json()  # clients event

            with client.websocket_connect(f"/ws/mobile?pin={pairing['pin']}") as mobile_ws:
                paired_msg = mobile_ws.receive_json()
                assert paired_msg["type"] == "paired"
                device_token = paired_msg["device_token"]
                assert device_token

                # Desktop receives updated mobile count
                clients_msg = desktop_ws.receive_json()
                assert clients_msg["type"] == "clients"
                assert clients_msg["mobile_count"] == 1

                # Rotate PIN — old device_token must still reconnect cleanly
                rotated = client.post("/api/pairing/rotate").json()
                assert len(rotated["pin"]) == 4

                # Trigger answer generation via REST and verify streaming fan-out to both WS clients
                resp = client.post(
                    "/api/answer/trigger",
                    json={"action": "generate", "question": "Tell me about Cuevo."},
                )
                assert resp.status_code == 200

                mobile_events = []
                for _ in range(10):
                    ev = mobile_ws.receive_json()
                    mobile_events.append(ev)
                    if ev["type"] == "answer_done":
                        break

                types_seen = [e["type"] for e in mobile_events]
                assert "answer_start" in types_seen
                assert "answer_delta" in types_seen
                assert types_seen[-1] == "answer_done"
                final_ev = mobile_events[-1]
                assert "low-latency sync" in final_ev["teleprompter_text"]
                # Markdown bold stripped for VoiceScrollEngine
                assert "**" not in final_ev["teleprompter_text"]

                # Sync profile & AI settings directly from mobile over WS
                mobile_ws.send_json(
                    {
                        "type": "sync_profile",
                        "target_role": "Principal Systems Engineer",
                        "personal_context": "12 years distributed systems experience",
                        "resume_text": "Built global replication engine",
                        "extra_notes": "Emphasize P99 improvements",
                        "tone": "conversational",
                        "default_answer_format": "natural_flow",
                    }
                )
                prof_ack = None
                for _ in range(5):
                    ev = mobile_ws.receive_json()
                    if ev["type"] == "profile_synced":
                        prof_ack = ev
                        break
                assert prof_ack is not None
                assert prof_ack["name"] == "Principal Systems Engineer"

                active_profile = service.db.get_active_profile()
                assert active_profile is not None
                assert "12 years distributed systems" in active_profile.personal_context
                assert "Built global replication engine" in active_profile.resume_text

                mobile_ws.send_json(
                    {
                        "type": "sync_settings",
                        "llm_provider": "gemini",
                        "gemini_model": "gemini-2.5-flash-lite",
                    }
                )
                set_ack = None
                for _ in range(5):
                    ev = mobile_ws.receive_json()
                    if ev["type"] == "settings_synced":
                        set_ack = ev
                        break
                assert set_ack is not None
                assert service.settings_store.get().gemini_model == "gemini-2.5-flash-lite"

                # Interviewer transcript broadcast reaches mobile client too
                tr_resp = client.post(
                    "/api/transcript/manual",
                    json={"text": "Tell me about replication tradeoffs.", "is_final": True},
                )
                assert tr_resp.status_code == 200
                tr_ev = mobile_ws.receive_json()
                assert tr_ev["type"] == "transcript"
                assert "replication tradeoffs" in tr_ev["item"]["text"]

                # Trigger answer directly from mobile phone over WS
                mobile_ws.send_json({"type": "generate", "format": "cue_cards"})
                mobile_gen_events = []
                for _ in range(10):
                    ev = mobile_ws.receive_json()
                    mobile_gen_events.append(ev)
                    if ev["type"] == "answer_done":
                        break
                assert mobile_gen_events[-1]["type"] == "answer_done"

                # Push Studio Script to phone
                push_resp = client.post(
                    "/api/scripts/push",
                    json={"title": "Demo Intro", "content": "Welcome to our product demo."},
                )
                assert push_resp.status_code == 200
                script_ev = mobile_ws.receive_json()
                assert script_ev["type"] == "script_push"
                assert script_ev["title"] == "Demo Intro"
                assert script_ev["content"] == "Welcome to our product demo."

            # Reconnect using saved device_token after PIN rotation
            with client.websocket_connect(f"/ws/mobile?token={device_token}") as mobile_reconnected:
                re_paired = mobile_reconnected.receive_json()
                assert re_paired["type"] == "paired"
                assert re_paired["device_token"] == device_token
