"""
173639, for macs: swift-test and make-app pick the caller's checkout from MICA_CWD.
Installed as scripts/tests/test_worktree_checkout_macs.py: run `uv run python -m unittest` or pytest there.
Before installing, set SWIFT_SCRIPTS_DIR to the draft macs/ folder and MACS_SCRIPTS_DIR to fx-macroscope's
.microspace/reported-scripts; set SWIFT_SCRIPTS_DIR to the live folder as well to see it fail on today's scripts.
"""

from __future__ import annotations

import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types   import ModuleType
from unittest import mock

LIVE    = Path(os.environ.get("MACS_SCRIPTS_DIR") or Path(__file__).resolve().parents[2] / ".microspace" / "reported-scripts").resolve()
SCRIPTS = Path(os.environ.get("SWIFT_SCRIPTS_DIR") or LIVE).resolve()
sys.path.insert(0, str(SCRIPTS))
# the draft folder holds only the changed scripts: _build_slot comes from the live folder
sys.path.append(str(LIVE))

AGENT = "2026-12-13-014311+0800-bli-173639-engineer"
ARGS  = ["--item", "none"]


def load_script(name: str) -> ModuleType:
    spec   = importlib.util.spec_from_file_location(name.replace("-", "_") + "_173639", SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


class MacsWorktreeCheckoutTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.main = Path(folder.name).resolve()
        (self.main / "Package.swift").write_text("", encoding="utf-8")
        (self.main / "scripts").mkdir()
        (self.main / "scripts" / "make-app").write_text("", encoding="utf-8")
        self.worktree = self.main / "worktrees" / "bli-173639-engineer"
        (self.worktree / "scripts").mkdir(parents=True)
        (self.worktree / "Package.swift").write_text("", encoding="utf-8")
        (self.worktree / "scripts" / "make-app").write_text("", encoding="utf-8")
        self.script   = load_script("swift-test")
        self.make_app = load_script("make-app")
        self.script.WORKSPACE_ROOT = self.main

    def environment(self, mica_cwd: Path | None, agent: str | None = AGENT) -> None:
        patch = mock.patch.dict(os.environ)
        patch.start()
        self.addCleanup(patch.stop)
        os.environ.pop("MICA_CWD", None)
        os.environ.pop("MICA_AGENT", None)
        if mica_cwd is not None:
            os.environ["MICA_CWD"] = str(mica_cwd)
        if agent is not None:
            os.environ["MICA_AGENT"] = agent

    def swift_test_root(self, mica_cwd: Path | None = None, cwd: Path | None = None) -> Path:
        self.environment(mica_cwd)
        return self.script.SwiftTestRun.from_argv(ARGS, cwd or self.main).root

    def make_app_root(self, mica_cwd: Path | None, agent: str | None = AGENT) -> Path | None:
        self.environment(mica_cwd, agent)
        return self.make_app.Build.from_argv(ARGS).to_root(self.main)

    def test_inside_a_worktree_it_is_that_worktree(self) -> None:
        self.assertEqual(self.swift_test_root(self.worktree), self.worktree)

    def test_from_worktrees_it_is_the_agents_own_worktree_never_main(self) -> None:
        self.assertEqual(self.swift_test_root(self.main / "worktrees"), self.worktree)

    def test_from_worktrees_with_no_worktree_is_refused(self) -> None:
        self.worktree.joinpath("Package.swift").unlink()
        self.worktree.joinpath("scripts", "make-app").unlink()
        self.worktree.joinpath("scripts").rmdir()
        self.worktree.rmdir()
        with self.assertRaises(Exception) as caught:
            self.swift_test_root(self.main / "worktrees")
        self.assertEqual(type(caught.exception).__name__, "CheckoutError")

    def test_at_the_root_it_is_main(self) -> None:
        self.assertEqual(self.swift_test_root(self.main), self.main)

    def test_without_mica_cwd_the_working_directory_decides(self) -> None:
        self.assertEqual(self.swift_test_root(None, self.worktree), self.worktree)

    def test_make_app_inside_a_worktree_builds_it(self) -> None:
        self.assertEqual(self.make_app_root(self.worktree), self.worktree)

    def test_make_app_from_worktrees_builds_the_agents_worktree(self) -> None:
        self.assertEqual(self.make_app_root(self.main / "worktrees"), self.worktree)

    def test_make_app_at_the_root_builds_main(self) -> None:
        self.assertEqual(self.make_app_root(self.main), self.main)

    def test_make_app_from_worktrees_with_no_worktree_is_refused(self) -> None:
        self.worktree.joinpath("scripts", "make-app").unlink()
        self.worktree.joinpath("scripts").rmdir()
        self.worktree.joinpath("Package.swift").unlink()
        self.worktree.rmdir()
        with self.assertRaises(Exception) as caught:
            self.make_app_root(self.main / "worktrees")
        self.assertEqual(type(caught.exception).__name__, "CheckoutError")

    def test_make_app_from_worktrees_with_no_agent_name_is_refused(self) -> None:
        with self.assertRaises(Exception) as caught:
            self.make_app_root(self.main / "worktrees", agent=None)
        self.assertEqual(type(caught.exception).__name__, "CheckoutError")


if __name__ == "__main__":
    unittest.main()
