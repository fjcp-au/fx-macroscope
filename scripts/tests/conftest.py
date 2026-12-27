"""
Clears MICA_CWD and MICA_AGENT for every script test, so a run under MICA never picks the tests' checkout from the agent's own (173639).
"""

from __future__ import annotations

import pytest


@pytest.fixture(autouse=True)
def no_caller_checkout(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MICA_CWD", raising=False)
    monkeypatch.delenv("MICA_AGENT", raising=False)
