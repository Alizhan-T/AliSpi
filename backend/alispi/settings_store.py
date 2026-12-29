"""Remembers Settings between launches: secrets in the system keychain, everything else in a JSON file."""

from __future__ import annotations

import json
import logging
import os
from pathlib import Path

from .config import RuntimeConfig

log = logging.getLogger("uvicorn.error")

SERVICE = "AliSpi"
SECRET_FIELDS = frozenset({"gemini_api_key", "openai_api_key", "github_token", "tavily_api_key"})
PLAIN_FIELDS = frozenset({
    "gemini_model", "openai_base_url", "openai_model", "ollama_url", "ollama_model", "searxng_url",
})


def settings_path() -> Path:
    default = Path.home() / "Library" / "Application Support" / "AliSpi" / "settings.json"
    return Path(os.getenv("ALISPI_SETTINGS_FILE", str(default))).expanduser()


def _read() -> dict:
    try:
        data = json.loads(settings_path().read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_settings(changes: dict[str, str]) -> bool:
    """Persist changed fields; an empty value forgets the field. Returns False if something was not saved."""
    import keyring

    data = _read()
    plain: dict[str, str] = data.get("settings", {})
    secrets: set[str] = set(data.get("secrets", []))
    ok = True
    for field, value in changes.items():
        if field in SECRET_FIELDS:
            try:
                if value:
                    keyring.set_password(SERVICE, field, value)
                    secrets.add(field)
                elif field in secrets:
                    keyring.delete_password(SERVICE, field)
                    secrets.discard(field)
            except Exception as exc:
                ok = False
                log.warning("Keychain did not accept %s: %s", field, type(exc).__name__)
        elif field in PLAIN_FIELDS:
            if value:
                plain[field] = value
            else:
                plain.pop(field, None)
    try:
        path = settings_path()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"settings": plain, "secrets": sorted(secrets)}, indent=2), encoding="utf-8")
    except OSError as exc:
        ok = False
        log.warning("Settings file was not saved: %s", exc)
    return ok


def load_settings(cfg: RuntimeConfig) -> None:
    """Apply saved settings on top of .env values. The keychain is touched only if a secret was saved."""
    data = _read()
    for field, value in data.get("settings", {}).items():
        if field in PLAIN_FIELDS and isinstance(value, str):
            setattr(cfg, field, value)
    secrets = [field for field in data.get("secrets", []) if field in SECRET_FIELDS]
    if not secrets:
        return
    import keyring

    for field in secrets:
        try:
            value = keyring.get_password(SERVICE, field)
        except Exception as exc:
            log.warning("Keychain did not return %s: %s", field, type(exc).__name__)
            continue
        if value:
            setattr(cfg, field, value)
