"""
Tests for the microspace's icon script (.microspace/safe-scripts/) and build script (.microspace/reported-scripts/).
"""

from __future__ import annotations

import importlib.util
import json
import os
import runpy
import signal
import subprocess
import sys
from pathlib     import Path
from types       import ModuleType
from typing      import Any

import pytest

MICROSPACE: Path = Path(__file__).resolve().parents[2] / ".microspace"
SAFE:       Path = Path(os.environ.get("SAFE_SCRIPTS_DIR", MICROSPACE / "safe-scripts"))
REPORTED:   Path = Path(os.environ.get("REPORTED_SCRIPTS_DIR", MICROSPACE / "reported-scripts"))

DIRECTORIES: dict[str, Path] = {"install-staged-icon": SAFE, "make-app": REPORTED}
SLOT_ARGS:   list[str]       = ["--item", "051737", "--priority", "top"]

# as the harness runs them: the script's own folder on the path, for _build_slot
if str(REPORTED) not in sys.path:
    sys.path.append(str(REPORTED))


def load(name: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), DIRECTORIES[name] / f"{name}.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


icon  = load("install-staged-icon")
build = load("make-app")


@pytest.fixture
def repo(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    (tmp_path / "Package.swift").write_text("", encoding="utf-8")
    (tmp_path / "Support/icon/AppIcon.icon").mkdir(parents=True)
    (tmp_path / "Support/icon/AppIcon.icon/icon.json").write_text('{"old": 1}', encoding="utf-8")
    staged = tmp_path / "docs/images/AppIcon.icon/Assets"
    staged.mkdir(parents=True)
    (staged / "1-layer.svg").write_text("<svg/>", encoding="utf-8")
    (staged.parent / "icon.json").write_text('{"new": 1}', encoding="utf-8")
    subprocess.run(["git", "init", "-q"], cwd=tmp_path, check=True)
    monkeypatch.setattr(icon, "WORKSPACE_ROOT", tmp_path)
    monkeypatch.setattr(sys, "argv", ["install-staged-icon"])
    return tmp_path


def manifest(path: Path) -> dict[str, Any]:
    return json.loads((path / "icon.json").read_text(encoding="utf-8"))


class TestInstallStagedIcon:
    def test_moves_the_staged_package_over_the_old_one(self, repo: Path, capsys: pytest.CaptureFixture[str]) -> None:
        assert icon.main() == 0
        assert manifest(repo / icon.TARGET) == {"new": 1}
        assert (repo / icon.TARGET / "Assets/1-layer.svg").is_file()
        assert not (repo / icon.STAGED).exists()
        assert manifest(repo / icon.REPLACED) == {"old": 1}
        out = capsys.readouterr().out
        assert "the old package is in tmp/AppIcon.icon.replaced/" in out
        assert "Support/" in out

    def test_a_previous_replaced_copy_gives_way(self, repo: Path) -> None:
        (repo / icon.REPLACED).mkdir(parents=True)
        (repo / icon.REPLACED / "stale").write_text("", encoding="utf-8")
        assert icon.main() == 0
        assert not (repo / icon.REPLACED / "stale").exists()

    def test_installs_when_there_is_no_old_package(self, repo: Path, capsys: pytest.CaptureFixture[str]) -> None:
        subprocess.run(["rm", "-rf", str(repo / icon.TARGET)], check=True)
        assert icon.main() == 0
        assert manifest(repo / icon.TARGET) == {"new": 1}
        assert "old package" not in capsys.readouterr().out

    def test_reports_an_unchanged_tree(self, repo: Path) -> None:
        subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "t"], cwd=repo, check=True)
        move = icon.IconMove.from_root(repo)
        assert move.status() == "git status: no changes (the staged package matched the old one)"

    def test_refuses_arguments(self, repo: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(sys, "argv", ["install-staged-icon", "--path", "/etc"])
        assert icon.main() == 2
        assert "takes no arguments" in capsys.readouterr().err

    @pytest.mark.parametrize(("breakage", "message"), [
        ("no-package-swift", "no Package.swift"),
        ("nothing-staged",   "nothing staged"),
        ("staged-symlink",   "nothing staged"),
        ("inner-symlink",    "holds a symlink"),
        ("no-manifest",      "icon.json is missing"),
        ("bad-json",         "not valid JSON"),
        ("not-utf8",         "not valid JSON"),
        ("json-array",       "not a JSON object"),
        ("no-support-dir",   "is not a directory"),
    ])
    def test_refuses_and_leaves_everything_alone(self, repo: Path, breakage: str, message: str,
                                                 capsys: pytest.CaptureFixture[str]) -> None:
        staged = repo / icon.STAGED
        match breakage:
            case "no-package-swift": (repo / "Package.swift").unlink()
            case "nothing-staged":   subprocess.run(["rm", "-rf", str(staged)], check=True)
            case "staged-symlink":
                subprocess.run(["rm", "-rf", str(staged)], check=True)
                staged.symlink_to(repo / "Support")
            case "inner-symlink":    (staged / "Assets/escape.svg").symlink_to("/etc/hosts")
            case "no-manifest":      (staged / "icon.json").unlink()
            case "bad-json":         (staged / "icon.json").write_text("{", encoding="utf-8")
            case "not-utf8":         (staged / "icon.json").write_bytes(b"\xff\xfe")
            case "json-array":       (staged / "icon.json").write_text("[]", encoding="utf-8")
            case "no-support-dir":   subprocess.run(["rm", "-rf", str(repo / "Support")], check=True)
        assert icon.main() == 1
        assert message in capsys.readouterr().err
        if breakage != "no-support-dir":
            assert manifest(repo / icon.TARGET) == {"old": 1}
        assert not (repo / icon.REPLACED).exists()

    def test_a_failed_move_puts_the_old_package_back(self, repo: Path, monkeypatch: pytest.MonkeyPatch,
                                                     capsys: pytest.CaptureFixture[str]) -> None:
        original = Path.rename

        def rename(self: Path, target: Path) -> Path:
            if self.name == "AppIcon.icon" and self.parent.name == "images":
                raise OSError("disk on fire")
            return original(self, target)

        monkeypatch.setattr(Path, "rename", rename)
        assert icon.main() == 1
        assert "is as it was: disk on fire" in capsys.readouterr().err
        assert manifest(repo / icon.TARGET) == {"old": 1}
        assert manifest(repo / icon.STAGED) == {"new": 1}

    def test_a_failed_first_install_has_nothing_to_restore(self, repo: Path, monkeypatch: pytest.MonkeyPatch) -> None:
        subprocess.run(["rm", "-rf", str(repo / icon.TARGET)], check=True)
        monkeypatch.setattr(Path, "rename", lambda self, target: (_ for _ in ()).throw(OSError("no")))
        assert icon.main() == 1
        assert not (repo / icon.TARGET).exists()


@pytest.mark.parametrize("argv", [["install-staged-icon", "extra"], ["make-app", "--release", "maybe"]])
def test_each_script_runs_as_a_program(monkeypatch: pytest.MonkeyPatch, argv: list[str]) -> None:
    monkeypatch.setattr(sys, "argv", argv)
    with pytest.raises(SystemExit) as exit:
        runpy.run_path(str(DIRECTORIES[argv[0]] / f"{argv[0]}.py"), run_name="__main__")
    assert exit.value.code == 2


class TestMakeApp:
    @pytest.fixture
    def runs(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> list[list[str]]:
        (tmp_path / "scripts").mkdir()
        (tmp_path / "scripts/make-app").write_text("", encoding="utf-8")
        monkeypatch.setattr(build, "WORKSPACE_ROOT", tmp_path)
        calls: list[list[str]] = []

        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            calls.append(argv)
            assert kwargs["cwd"] == tmp_path
            output = "\n".join(["Compiling", "a.swift:1: warning: unused", *[f"line {n}" for n in range(60)]])
            return subprocess.CompletedProcess(argv, 3, stdout=output)

        monkeypatch.setattr(build, "run_build", run)
        return calls

    @pytest.fixture(autouse=True)
    def slots(self, monkeypatch: pytest.MonkeyPatch) -> list[tuple[str, str]]:
        held: list[tuple[str, str]] = []

        def around(self: Any, run: Any) -> int:
            held.append((self.item, self.priority))
            return run()

        monkeypatch.setattr(build.BuildSlot, "around", around)
        return held

    @pytest.mark.parametrize(("argv", "config"), [([], "debug"), (["--release", "false"], "debug"),
                                                  (["--release", "true", "--local", "true"], "release")])
    def test_runs_exactly_make_app(self, runs: list[list[str]], slots: list[tuple[str, str]],
                                   monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str],
                                   argv: list[str], config: str) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", *argv, *SLOT_ARGS])
        assert build.main() == 3
        assert runs == [["/bin/zsh", "scripts/make-app", config]]
        assert slots == [("051737", "top")]
        out = capsys.readouterr().out
        assert f"make-app {config}: exit code 3" in out
        assert "warning/error lines: 1\na.swift:1: warning: unused" in out
        assert "line 59" in out and "line 19\n" not in out

    def test_refuses_a_non_boolean(self, runs: list[list[str]], monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", "--release", "; rm -rf /", *SLOT_ARGS])
        with pytest.raises(SystemExit):
            build.main()
        assert runs == []

    @pytest.mark.parametrize("argv", [[], ["--item", "051737"], ["--item", "12", "--priority", "top"]])
    def test_refuses_without_an_item_and_its_priority(self, runs: list[list[str]], slots: list[tuple[str, str]],
                                                      monkeypatch: pytest.MonkeyPatch, argv: list[str]) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", *argv])
        with pytest.raises(SystemExit):
            build.main()
        assert runs == [] and slots == []

    def test_no_item_ranks_high(self, runs: list[list[str]], slots: list[tuple[str, str]],
                                monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", "--item", "none"])
        build.main()
        assert slots == [("none", "high")]

    def test_refuses_without_make_app(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                      capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.setattr(sys, "argv", ["make-app", *SLOT_ARGS])
        assert build.main() == 2
        assert "no scripts/make-app" in capsys.readouterr().err


class TestMakeAppPreview:
    DEV: str = f"/x/{build.DEV_BINARY}"

    @pytest.fixture
    def root(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
        (tmp_path / "scripts").mkdir()
        (tmp_path / "scripts/make-app").write_text("", encoding="utf-8")
        monkeypatch.setattr(build, "WORKSPACE_ROOT", tmp_path)
        return tmp_path

    @pytest.fixture
    def events(self, monkeypatch: pytest.MonkeyPatch) -> list[str]:
        log: list[str] = []
        monkeypatch.setattr(build.BuildSlot, "around", lambda self, run: (log.append("slot"), run())[1])
        monkeypatch.setattr(build, "run_build",
                            lambda argv, cwd, tail_lines: (log.append(f"build {argv[-1]} in {cwd.name}"),
                                               subprocess.CompletedProcess(argv, 0, stdout="ok"))[1])
        monkeypatch.setattr(build.subprocess, "run",
                            lambda argv, **kw: (log.append("open " + " ".join(argv[1:])),
                                                subprocess.CompletedProcess(argv, 0, stdout=""))[1])
        monkeypatch.setattr(build.Previews, "from_host", classmethod(lambda cls: cls([], [])))
        return log

    def test_a_preview_builds_debug_then_opens_the_bundle(self, root: Path, events: list[str],
                                                          monkeypatch: pytest.MonkeyPatch,
                                                          capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "side-panel", *SLOT_ARGS])
        assert build.main() == 0
        assert events == ["slot", f"build debug in {root.name}",
                          f"open -n {root}/tmp/FXMacroscope-dev.app --args -PreviewScreen side-panel"]
        assert "preview side-panel: opened" in capsys.readouterr().out

    def test_a_preview_builds_in_its_worktree(self, root: Path, events: list[str],
                                              monkeypatch: pytest.MonkeyPatch) -> None:
        (root / "worktrees/bli-1/scripts").mkdir(parents=True)
        (root / "worktrees/bli-1/scripts/make-app").write_text("", encoding="utf-8")
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", "--worktree", "bli-1", *SLOT_ARGS])
        assert build.main() == 0
        assert events[1] == "build debug in bli-1"
        assert events[2].startswith(f"open -n {root}/worktrees/bli-1/tmp/FXMacroscope-dev.app")

    def test_a_missing_worktree_refuses(self, root: Path, events: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", "--worktree", "nope", *SLOT_ARGS])
        assert build.main() == 2
        assert events == []

    def test_a_failed_build_opens_nothing(self, root: Path, events: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(build, "run_build",
                            lambda argv, cwd, tail_lines: subprocess.CompletedProcess(argv, 3, stdout="bad"))
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", *SLOT_ARGS])
        assert build.main() == 3
        assert not any(event.startswith("open") for event in events)

    def test_an_open_that_fails_is_reported(self, root: Path, events: list[str], monkeypatch: pytest.MonkeyPatch,
                                            capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build.subprocess, "run", lambda argv, **kw: subprocess.CompletedProcess(argv, 1))
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", *SLOT_ARGS])
        assert build.main() == 1
        assert "open failed (1)" in capsys.readouterr().out

    def test_a_cpu_fixture_run_blocks_a_preview(self, root: Path, events: list[str], monkeypatch: pytest.MonkeyPatch,
                                                capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build.Previews, "from_host", classmethod(lambda cls: cls([], [7])))
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", *SLOT_ARGS])
        assert build.main() == 1
        assert events == [] and "CPU fixture" in capsys.readouterr().err

    @pytest.mark.parametrize("argv", [["--preview", "Bad Name"], ["--preview", "a", "--release", "true"],
                                      ["--preview", "a", "--preview-stop", "true"], ["--worktree", "w"],
                                      ["--preview-stop", "true", "--release", "true"],
                                      ["--preview", "a", "--worktree", "../x"]])
    def test_bad_combinations_are_refused(self, root: Path, events: list[str], monkeypatch: pytest.MonkeyPatch,
                                          argv: list[str]) -> None:
        monkeypatch.setattr(sys, "argv", ["make-app", *argv, *SLOT_ARGS])
        with pytest.raises(SystemExit):
            build.main()
        assert events == []

    def test_the_host_listing_tells_previews_from_fixtures_and_the_real_app(self, monkeypatch: pytest.MonkeyPatch) -> None:
        listing = "\n".join([f" 11 {self.DEV} -PreviewScreen a", f"12 {self.DEV} -CPUFixtureRows 9",
                             "13 /Applications/FXMacroscope.app/Contents/MacOS/fx-macroscope",
                             f"14 {self.DEV}", "x junk"])
        monkeypatch.setattr(build.subprocess, "run", lambda argv, **kw: subprocess.CompletedProcess(argv, 0, stdout=listing))
        found = build.Previews.from_host()
        assert (found.previews, found.fixtures) == ([11], [12])

    def test_stop_quits_previews_and_waits(self, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
        sent: list[tuple[int, int]] = []
        gone: set[int] = set()

        def kill(pid: int, sig: int) -> None:
            if sig == 0 and pid in gone:
                raise ProcessLookupError
            if sig == signal.SIGTERM:
                sent.append((pid, sig))
                gone.add(pid)
                if pid == 2:
                    raise ProcessLookupError

        monkeypatch.setattr(build.os, "kill", kill)
        assert build.Previews([1, 2], []).report_stop() == 0
        assert sent == [(1, signal.SIGTERM), (2, signal.SIGTERM)]
        assert "quit 2 preview(s)" in capsys.readouterr().out

    def test_stop_with_none_open_says_so(self, root: Path, monkeypatch: pytest.MonkeyPatch,
                                         capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build.Previews, "from_host", classmethod(lambda cls: cls([], [])))
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview-stop", "true", "--item", "none"])
        assert build.main() == 0
        assert "no preview was open" in capsys.readouterr().out

    def test_stop_times_out_on_a_stubborn_process(self, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(build.os, "kill", lambda pid, sig: None)
        monkeypatch.setattr(build, "QUIT_WAIT", 0.0)
        assert build.Previews([5], []).stop() == [5]

    def test_stop_that_times_out_names_the_survivors_and_fails(self, monkeypatch: pytest.MonkeyPatch,
                                                               capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build.os, "kill", lambda pid, sig: None)
        monkeypatch.setattr(build, "QUIT_WAIT", 0.0)
        assert build.Previews([5, 6], []).report_stop() == 1
        captured = capsys.readouterr()
        assert "5, 6" in captured.err and "quit" not in captured.out

    def test_a_surviving_preview_stops_the_run_before_the_build(self, root: Path, events: list[str],
                                                                monkeypatch: pytest.MonkeyPatch,
                                                                capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(build.Previews, "from_host", classmethod(lambda cls: cls([5], [])))
        monkeypatch.setattr(build.os, "kill", lambda pid, sig: None)
        monkeypatch.setattr(build, "QUIT_WAIT", 0.0)
        monkeypatch.setattr(sys, "argv", ["make-app", "--preview", "a", *SLOT_ARGS])
        assert build.main() == 1
        assert events == [] and "would not quit (pid 5)" in capsys.readouterr().err
