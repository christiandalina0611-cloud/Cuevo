from __future__ import annotations

from pathlib import Path
from typing import AsyncIterator

from fastapi.testclient import TestClient

from app.llm.generator import LLMGenerator
from app.main import CuevoService, create_app
from app.models import AppSettings


class StubLLM(LLMGenerator):
    async def stream_answer(
        self,
        settings: AppSettings,
        system_prompt: str,
        user_prompt: str,
    ) -> AsyncIterator[str]:
        yield "I scaled our ingestion pipeline to 50k events per second."


def test_api_health_settings_masking_and_file_extract(tmp_path: Path):
    service = CuevoService(data_dir=tmp_path, llm_generator=StubLLM())
    app = create_app(service)

    with TestClient(app) as client:
        health = client.get("/api/health")
        assert health.status_code == 200
        assert health.json()["ok"] is True

        # Update settings with an API key and verify masking
        put_res = client.put(
            "/api/settings",
            json={
                "gemini_api_key": "AIzaSyExampleSecretKey123456",
                "gemini_model": "gemini-2.5-flash-lite",
                "auto_vad": True,
            },
        )
        assert put_res.status_code == 200
        body = put_res.json()
        assert body["has_gemini_key"] is True
        assert body["gemini_key_preview"].startswith("AIza")
        assert "ExampleSecret" not in body["gemini_key_preview"]
        assert body["gemini_model"] == "gemini-2.5-flash-lite"
        assert body["auto_vad"] is True

        # Saving masked value back must not overwrite actual key
        client.put("/api/settings", json={"gemini_api_key": body["gemini_key_preview"]})
        assert service.settings_store.get().gemini_api_key == "AIzaSyExampleSecretKey123456"

        # Upload .md file extraction
        extract = client.post(
            "/api/context/extract-file",
            files={"file": ("resume.md", b"# Senior Engineer\nBuilt fast APIs.", "text/markdown")},
        )
        assert extract.status_code == 200
        assert "Built fast APIs." in extract.json()["text"]

        # Manual transcript + answer generation logs into session history
        tr = client.post(
            "/api/transcript/manual",
            json={"text": "Tell me about your highest-throughput system.", "is_final": True},
        )
        assert tr.status_code == 200

        with client.websocket_connect("/ws/desktop") as ws:
            _ = ws.receive_json()  # status
            _ = ws.receive_json()  # clients
            ans = client.post("/api/answer/trigger", json={"action": "generate", "format": "natural_flow"})
            assert ans.status_code == 200
            for _ in range(10):
                ev = ws.receive_json()
                if ev["type"] == "answer_done":
                    break

        sessions = client.get("/api/sessions").json()
        assert len(sessions) == 1
        assert "highest-throughput" in sessions[0]["question"]
        assert "50k events per second" in sessions[0]["answer"]
