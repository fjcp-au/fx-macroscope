"""
Tests for the swift-test-outside unsafe script (.microspace/unsafe-scripts/): the one way to run the outside
suite, behind the human's approval (220722). It hands its arguments to swift-test's own run, with the approval set.
"""

from __future__ import annotations

import importlib.util
import os
import sys
from pathlib import Path
from types   import ModuleType

import pytest

MICROSPACE: Path = Path(__file__).resolve().parents[2] / ".microspace"
REPORTED:   Path = Path(os.environ.get("REPORTED_SCRIPTS_DIR", MICROSPACE / "reported-scripts"))
UNSAFE:     Path = Path(os.environ.get("UNSAFE_SCRIPTS_DIR", MICROSPACE / "unsafe-scripts"))
SCRIPT:     Path = UNSAFE / "swift-test-outside.py"

# as the harness runs a script: only its own folder known, so the script finds the reported one itself
if str(REPORTED) not in sys.path:
    sys.path.append(str(REPORTED))


def load() -> ModuleType:
    spec = importlib.util.spec_from_file_location("swift_test_outside", SCRIPT)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


outside = load()


class FakeSwiftTest:
    def __init__(self, returncode: int = 0) -> None:
        self.returncode = returncode
        self.sandboxed  = False
        self.argv:      list[str]  = []
        self.via:       str | None = "unset"

    def is_sandboxed(self) -> bool:
        return self.sandboxed

    def main(self) -> int:
        self.argv = list(sys.argv)
        self.via  = os.environ.get(outside.OUTSIDE_VIA_VAR)
        return self.returncode


@pytest.fixture
def swift_test(monkeypatch: pytest.MonkeyPatch) -> FakeSwiftTest:
    fake = FakeSwiftTest()
    monkeypatch.setattr(outside, "swift_test_script", lambda: fake)
    monkeypatch.delenv(outside.OUTSIDE_VIA_VAR, raising=False)
    return fake


class TestRun:
    def test_the_arguments_go_to_swift_test_with_outside_true_and_the_approval_set(
            self, swift_test: FakeSwiftTest, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["swift-test-outside", "--item", "220722", "--priority", "top",
                                          "--filter", "OutsideShellRevealTests", "--root", "/work/ms"])
        assert outside.main() == 0
        assert swift_test.argv == ["swift-test-outside", "--item", "220722", "--priority", "top",
                                   "--filter", "OutsideShellRevealTests", "--root", "/work/ms",
                                   "--outside", "true"]
        assert swift_test.via == outside.OUTSIDE_VIA

    def test_its_exit_code_is_swift_tests(self, swift_test: FakeSwiftTest, monkeypatch: pytest.MonkeyPatch) -> None:
        swift_test.returncode = 75
        monkeypatch.setattr(sys, "argv", ["swift-test-outside", "--item", "none"])
        assert outside.main() == 75

    def test_the_approval_does_not_outlive_the_run(self, swift_test: FakeSwiftTest,
                                                   monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["swift-test-outside", "--item", "none"])
        outside.main()
        assert outside.OUTSIDE_VIA_VAR not in os.environ

    def test_the_outside_argument_is_not_the_callers_to_set(self, swift_test: FakeSwiftTest,
                                                            monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["swift-test-outside", "--item", "none", "--outside", "false"])
        assert outside.main() == 2
        assert swift_test.argv == []

    def test_inside_the_sandbox_it_refuses_and_runs_nothing(self, swift_test: FakeSwiftTest,
                                                            monkeypatch: pytest.MonkeyPatch,
                                                            capsys: pytest.CaptureFixture[str]) -> None:
        swift_test.sandboxed = True
        monkeypatch.setattr(sys, "argv", ["swift-test-outside", "--item", "none"])
        assert outside.main() == 2
        assert "unsandboxed" in capsys.readouterr().out
        assert swift_test.argv == []


class TestSwiftTestScript:
    def test_the_reported_script_is_the_one_beside_this_checkouts_scripts(self) -> None:
        module = outside.swift_test_script()
        assert module.OUTSIDE_VIA_VAR == outside.OUTSIDE_VIA_VAR and module.OUTSIDE_VIA == outside.OUTSIDE_VIA
        assert callable(module.main)

    def test_the_reported_folder_joins_the_path_when_the_harness_left_it_off(self,
                                                                             monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "path", [entry for entry in sys.path if entry != str(outside.REPORTED_SCRIPTS)])
        monkeypatch.setattr(outside, "REPORTED_SCRIPTS", REPORTED)
        monkeypatch.setattr(sys, "path", [entry for entry in sys.path if entry != str(REPORTED)])
        outside.swift_test_script()
        assert str(REPORTED) in sys.path


class TestFrontMatter:
    def header(self) -> str:
        return SCRIPT.read_text(encoding="utf-8").split("# ---")[1]

    def test_it_is_an_unsafe_script(self) -> None:
        assert SCRIPT.parent.name == "unsafe-scripts"

    def test_it_takes_the_runs_arguments_and_no_outside(self) -> None:
        names = [line.split(":", 1)[1].strip() for line in self.header().splitlines() if line.startswith("#   - name:")]
        assert names == ["item", "priority", "filter", "root"]

    def test_it_says_it_asks_the_human_every_call(self) -> None:
        text = self.header()
        assert "unsandboxed true" in text and "approval" in text
