"""Saved settings survive a restart, and secrets never reach the settings file."""

from fastapi.testclient import TestClient

from alispi import exporter
from alispi.config import RuntimeConfig, config
from alispi.server import app
from alispi.settings_store import load_settings, settings_path


def test_settings_survive_restart_and_can_be_forgotten(monkeypatch, isolated_settings) -> None:
    for field in ("gemini_api_key", "openai_base_url"):
        monkeypatch.setattr(config, field, getattr(config, field))
    client = TestClient(app, base_url="http://127.0.0.1:8765")
    reply = client.post("/config", json={"gemini_api_key": " secret-123 ", "openai_base_url": "https://openrouter.ai/api/v1"})
    assert reply.json()["settings_saved"] is True
    assert "secret-123" not in reply.text and "secret-123" not in settings_path().read_text()

    restarted = RuntimeConfig()
    load_settings(restarted)
    assert restarted.gemini_api_key == "secret-123"
    assert restarted.openai_base_url == "https://openrouter.ai/api/v1"

    client.post("/config", json={"gemini_api_key": ""})
    assert not isolated_settings.items
    forgotten = RuntimeConfig(gemini_api_key="")
    load_settings(forgotten)
    assert forgotten.gemini_api_key == ""


def test_video_prefers_720p_only_when_streams_can_be_merged() -> None:
    assert exporter._video_format(can_merge=True).startswith("bestvideo[height<=720]")
    assert "+" not in exporter._video_format(can_merge=False)
    assert exporter._find_ffmpeg()
