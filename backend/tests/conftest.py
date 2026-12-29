"""Tests never touch the real keychain or the user's saved settings."""

import keyring
import pytest
from keyring.backend import KeyringBackend


class MemoryKeyring(KeyringBackend):
    priority = 1

    def __init__(self) -> None:
        self.items: dict[tuple[str, str], str] = {}

    def set_password(self, service: str, username: str, password: str) -> None:
        self.items[service, username] = password

    def get_password(self, service: str, username: str) -> str | None:
        return self.items.get((service, username))

    def delete_password(self, service: str, username: str) -> None:
        del self.items[service, username]


@pytest.fixture(autouse=True)
def isolated_settings(monkeypatch, tmp_path):
    previous = keyring.get_keyring()
    store = MemoryKeyring()
    keyring.set_keyring(store)
    monkeypatch.setenv("ALISPI_SETTINGS_FILE", str(tmp_path / "settings.json"))
    yield store
    keyring.set_keyring(previous)
