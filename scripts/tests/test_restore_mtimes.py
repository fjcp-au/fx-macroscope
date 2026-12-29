"""
Tests for scripts/restore-mtimes.py (111103): unchanged files get their saved time back after a fresh checkout.
"""

from __future__ import annotations

import importlib.util
import os
import subprocess
from pathlib import Path

import pytest

SCRIPT: Path = Path(__file__).resolve().parents[1] / "restore-mtimes.py"

spec = importlib.util.spec_from_file_location("restore_mtimes_111103", SCRIPT)
assert spec and spec.loader
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

OLD: int = 1_700_000_000_000_000_000


@pytest.fixture
def repo(tmp_path: Path) -> Path:
    root = tmp_path / "repo"
    root.mkdir()
    (root / "a.swift").write_text("a")
    (root / "b.swift").write_text("b")
    (root / "sub").mkdir()
    (root / "sub" / "c.swift").write_text("c")
    (root / "link").symlink_to("a.swift")
    subprocess.run(["git", "init", "-q"], cwd=root, check=True)
    subprocess.run(["git", "add", "-A"], cwd=root, check=True)
    for p in ("a.swift", "b.swift", "sub/c.swift"):
        os.utime(root / p, ns=(OLD, OLD))
    return root


def mtime(root: Path, rel: str) -> int:
    return (root / rel).stat().st_mtime_ns


def test_unchanged_files_get_their_times_back(repo: Path, tmp_path: Path) -> None:
    times = tmp_path / "times.json"
    assert mod.save(repo, times) == 0
    for p in ("a.swift", "b.swift", "sub/c.swift"):
        os.utime(repo / p)
    assert mod.restore(repo, times) == 0
    assert [mtime(repo, p) for p in ("a.swift", "b.swift", "sub/c.swift")] == [OLD] * 3


def test_an_edited_file_keeps_its_checkout_time(repo: Path, tmp_path: Path) -> None:
    times = tmp_path / "times.json"
    mod.save(repo, times)
    (repo / "a.swift").write_text("changed")
    os.utime(repo / "b.swift")
    mod.restore(repo, times)
    assert mtime(repo, "a.swift") != OLD
    assert mtime(repo, "b.swift") == OLD


def test_an_added_file_keeps_its_time(repo: Path, tmp_path: Path) -> None:
    times = tmp_path / "times.json"
    mod.save(repo, times)
    (repo / "new.swift").write_text("n")
    subprocess.run(["git", "add", "new.swift"], cwd=repo, check=True)
    before = mtime(repo, "new.swift")
    mod.restore(repo, times)
    assert mtime(repo, "new.swift") == before


def test_a_removed_file_is_skipped(repo: Path, tmp_path: Path) -> None:
    times = tmp_path / "times.json"
    mod.save(repo, times)
    (repo / "b.swift").unlink()
    assert mod.restore(repo, times) == 0


@pytest.mark.parametrize("content", [None, "not json", "[1, 2]", '{"a.swift": 5}', '{"a.swift": {"sha256": "x"}}'])
def test_a_missing_or_damaged_list_changes_nothing(repo: Path, tmp_path: Path, content: str | None) -> None:
    times = tmp_path / "times.json"
    if content is not None:
        times.write_text(content)
    os.utime(repo / "a.swift")
    before = mtime(repo, "a.swift")
    assert mod.restore(repo, times) == 0
    assert mtime(repo, "a.swift") == before


def test_the_command_line_saves_and_restores(repo: Path, tmp_path: Path) -> None:
    times = tmp_path / "t" / "times.json"
    assert mod.main.__module__
    import sys
    argv = sys.argv
    try:
        sys.argv = ["x", "--root", str(repo), "--save", str(times)]
        assert mod.main() == 0
        os.utime(repo / "a.swift")
        sys.argv = ["x", "--root", str(repo), "--restore", str(times)]
        assert mod.main() == 0
    finally:
        sys.argv = argv
    assert mtime(repo, "a.swift") == OLD
