"""
A copy kept here so no sibling checkout is needed on the GitHub runner must match its owner's file.
Skips where fx-scopekit is not checked out beside this repo (the runner).
"""

from __future__ import annotations

from pathlib import Path

import pytest

ROOT   = Path(__file__).resolve().parents[2]
COPIES = {"Tests/fx-macroscope-tests/Fixtures/stand-in-mica.py": "Tests/MicroProtocolTests/Fixtures/stand-in-mica.py"}


def sibling() -> Path | None:
    """The fx-scopekit checkout beside this repo, or beside the repo whose worktree this is."""
    return next((each / "fx-scopekit" for each in ROOT.parents[:3] if (each / "fx-scopekit" / "Package.swift").is_file()), None)


@pytest.mark.parametrize("copy", COPIES)
def test_the_copy_matches_its_owner(copy: str) -> None:
    scopekit = sibling()
    if scopekit is None:
        pytest.skip("fx-scopekit is not checked out beside this repo")

    assert (ROOT / copy).read_bytes() == (scopekit / COPIES[copy]).read_bytes()
