"""
Tests for the swift-test reported script (.microspace/reported-scripts/): its run with the outside suite
and without it, `--skip-update` inside the sandbox (150134), and the sweep for orphaned test helpers
after a run on the host (20261115111742).
"""

from __future__ import annotations

import importlib.util
import os
import signal
import subprocess
import sys
from pathlib         import Path
from types           import ModuleType
from typing          import Any

import pytest

MICROSPACE: Path = Path(__file__).resolve().parents[2] / ".microspace"
REPORTED:   Path = Path(os.environ.get("REPORTED_SCRIPTS_DIR", MICROSPACE / "reported-scripts"))
SLOT_ARGS:  list[str] = ["--item", "051737", "--priority", "top"]

# as the harness runs it: the script's own folder on the path, for _build_slot
if str(REPORTED) not in sys.path:
    sys.path.append(str(REPORTED))


def load() -> ModuleType:
    spec = importlib.util.spec_from_file_location("swift_test", REPORTED / "swift-test.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


script = load()

ROOT:    Path = Path("/work/fx-macroscope")
NOWHERE: Path = Path("/nowhere/at/all")
HELPER: str  = f"/usr/bin/swiftpm-testing-helper --test-bundle-path {ROOT}/tmp/swift-build/debug/fx-macroscopePackageTests.xctest"


def ps_output(*rows: tuple[int, int, str]) -> str:
    return "\n".join(f"{pid:>6} {ppid:>6}    45:12 {command}" for pid, ppid, command in rows)


class TestOrphans:
    def test_an_orphaned_helper_of_this_build_is_found(self) -> None:
        sweep = script.OrphanSweep.from_ps_output(ROOT, ps_output((48994, 1, HELPER)))
        assert [o.pid for o in sweep.orphans] == [48994]
        assert sweep.orphans[0].to_line() == f"pid 48994, up 45:12: {HELPER}"

    @pytest.mark.parametrize("row", [
        (500, 321, HELPER),                                                       # its run is still there
        (501, 1, HELPER.replace(str(ROOT), "/elsewhere/fx-isoscope")),          # another checkout's
        (502, 1, f"/usr/bin/swift-frontend -c {ROOT}/tmp/swift-build/a.swift"),  # not a test helper
        (503, 1, "/sbin/launchd"),
        (504, 1, HELPER.replace("tmp/swift-build/", "tmp/swift-build-ios/")),   # a sibling scratch dir
        (505, 1, f"/usr/bin/less {ROOT}/tmp/swift-build/debug/x.xctest/Contents/Info.plist"),  # only names the bundle
        (506, 1, ""),
    ])
    def test_other_processes_are_left_alone(self, row: tuple[int, int, str]) -> None:
        assert script.OrphanSweep.from_ps_output(ROOT, ps_output(row)).orphans == []

    def test_the_bundles_own_executable_is_found(self) -> None:
        bundle = f"{ROOT}/tmp/swift-build/debug/fx-macroscopePackageTests.xctest/Contents/MacOS/fx-macroscopePackageTests"
        sweep  = script.OrphanSweep.from_ps_output(ROOT, ps_output((9, 1, f"{bundle} --testing-library swift-testing")))
        assert [o.pid for o in sweep.orphans] == [9]

    def test_a_header_or_garbage_line_is_skipped(self) -> None:
        output = "  PID  PPID  ELAPSED COMMAND\n\nnonsense\n" + ps_output((7, 1, HELPER))
        assert [o.pid for o in script.OrphanSweep.from_ps_output(ROOT, output).orphans] == [7]

    def test_a_report_names_logs_and_stops_them(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                capsys: pytest.CaptureFixture[str]) -> None:
        signals: list[tuple[int, int]] = []
        alive = {48994}

        def kill(pid: int, signum: int) -> None:
            signals.append((pid, signum))
            if signum == 0 and pid not in alive:
                raise ProcessLookupError
            if signum == signal.SIGKILL:
                alive.discard(pid)

        monkeypatch.setattr(script.os, "kill", kill)
        monkeypatch.setattr(script, "STOP_GRACE", 0.05)
        sweep = script.OrphanSweep.from_ps_output(tmp_path, ps_output((48994, 1, HELPER.replace(str(ROOT), str(tmp_path)))))
        sweep.report("after this run (exit code 0)", script.SwiftTestRun(filter="OutsideShellRevealTests", root=tmp_path))
        assert "orphaned test helpers after this run (exit code 0), stopped:\n  pid 48994" in capsys.readouterr().out
        assert (48994, signal.SIGTERM) in signals and (48994, signal.SIGKILL) in signals
        log = (tmp_path / script.ORPHAN_LOG).read_text(encoding="utf-8")
        assert "after this run (exit code 0), filter OutsideShellRevealTests:\n  pid 48994, up 45:12:" in log

    def test_no_orphans_says_nothing_and_writes_nothing(self, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        script.OrphanSweep(root=tmp_path, orphans=[]).report("after this run", script.SwiftTestRun(filter=None, root=tmp_path))
        assert capsys.readouterr().out == ""
        assert not (tmp_path / script.ORPHAN_LOG).exists()

    def test_a_process_already_gone_is_no_error(self, monkeypatch: pytest.MonkeyPatch) -> None:
        def kill(pid: int, signum: int) -> None:
            raise ProcessLookupError

        monkeypatch.setattr(script.os, "kill", kill)
        script.signal_quietly(1234, signal.SIGTERM)
        assert not script.is_alive(1234)

    def test_processes_are_listed_with_ps(self, monkeypatch: pytest.MonkeyPatch) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            assert argv[0] == "/bin/ps"
            return subprocess.CompletedProcess(argv, 0, stdout="  1  0  1:00 /sbin/launchd")

        monkeypatch.setattr(script.subprocess, "run", run)
        assert script.list_processes() == "  1  0  1:00 /sbin/launchd"


class FakeLibSystem:
    def __init__(self, answer: int) -> None:
        self.asked: list[tuple[int, None, int]] = []
        self.answer = answer

        def sandbox_check(pid: int, operation: None, filter_type: int) -> int:
            self.asked.append((pid, operation, filter_type))
            return self.answer

        self.sandbox_check = sandbox_check


class TestWhere:
    def test_the_kernel_saying_sandboxed_means_the_sandbox(self, monkeypatch: pytest.MonkeyPatch) -> None:
        lib = FakeLibSystem(answer=1)
        monkeypatch.setattr(script.ctypes, "CDLL", lambda path: lib)
        assert script.is_sandboxed()
        assert lib.asked == [(os.getpid(), None, script.FILTER_NONE)]

    def test_the_kernel_saying_not_sandboxed_means_the_host(self, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(script.ctypes, "CDLL", lambda path: FakeLibSystem(answer=0))
        assert not script.is_sandboxed()

    @pytest.mark.parametrize("error", [OSError("no such library"), AttributeError("sandbox_check")])
    def test_a_kernel_that_cannot_be_asked_counts_as_the_sandbox(self, error: Exception,
                                                                 monkeypatch: pytest.MonkeyPatch) -> None:
        def cdll(path: str) -> Any:
            raise error

        monkeypatch.setattr(script.ctypes, "CDLL", cdll)
        assert script.is_sandboxed()

    def test_the_real_kernel_answers(self) -> None:
        assert isinstance(script.is_sandboxed(), bool)


class TestSkipUpdate:
    def test_inside_the_sandbox_the_cached_clones_are_not_updated(self) -> None:
        assert "--skip-update" in script.SwiftTestRun(filter=None, root=ROOT).to_argv(on_host=False)

    def test_on_the_host_the_update_still_runs(self) -> None:
        assert "--skip-update" not in script.SwiftTestRun(filter=None, root=ROOT).to_argv(on_host=True)

    def test_the_flag_comes_before_the_filter(self) -> None:
        argv = script.SwiftTestRun(filter="SidebarTreeTests", root=ROOT).to_argv(on_host=False)
        assert argv[-3:] == ["--skip-update", "--filter", "SidebarTreeTests"]

    def test_the_printed_command_is_the_one_run(self, capsys: pytest.CaptureFixture[str]) -> None:
        run = script.SwiftTestRun(filter=None, root=ROOT)
        run.print_result(0, [], on_host=False)
        assert f"$ {' '.join(run.to_argv(on_host=False))}\n" in capsys.readouterr().out

    @pytest.mark.parametrize("error", [
        "error: unable to read tree (8f1c2a)",
        "error: an out-of-date resolved file was detected at /x/Package.resolved",
        "error: Dependencies could not be resolved because root depends on 'fx-scopekit' 20.5.0",
    ])
    def test_a_moved_pin_is_named(self, error: str, capsys: pytest.CaptureFixture[str]) -> None:
        script.SwiftTestRun(filter=None, root=ROOT).print_result(1, ["Fetching", error], on_host=False)
        out = capsys.readouterr().out
        assert script.PIN_MOVED_HINT.format(root=ROOT) in out
        assert "A pin move needs a host `swift package resolve`" in out and "docs/hard-won-knowledge.md" in out

    def test_no_hint_on_the_host(self, capsys: pytest.CaptureFixture[str]) -> None:
        lines = ["error: Dependencies could not be resolved because root depends on 'fx-scopekit' 20.5.0"]
        script.SwiftTestRun(filter=None, root=ROOT).print_result(1, lines, on_host=True)
        assert "pin may have moved" not in capsys.readouterr().out

    def test_no_hint_without_those_errors(self, capsys: pytest.CaptureFixture[str]) -> None:
        script.SwiftTestRun(filter=None, root=ROOT).print_result(1, ["error: cannot find 'x' in scope"], on_host=False)
        assert "pin may have moved" not in capsys.readouterr().out

    def test_the_run_passes_where_it_is(self, monkeypatch: pytest.MonkeyPatch) -> None:
        seen: list[list[str]] = []

        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            seen.append(argv)
            return subprocess.CompletedProcess(argv, 0, stdout="")

        monkeypatch.setattr(script, "run_build", run)
        script.SwiftTestRun(filter=None, root=ROOT).execute(on_host=False)
        assert "--skip-update" in seen[0]


class TestChunks:
    """202904: the whole suite never finished as one run, so no filter runs it as chunks."""

    def run_all(self, monkeypatch: pytest.MonkeyPatch, filter_: str | None, codes: list[int]) -> tuple[int, list[list[str]]]:
        seen: list[list[str]] = []

        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            seen.append(argv)
            return subprocess.CompletedProcess(argv, codes[len(seen) - 1], stdout="")

        monkeypatch.setattr(script, "run_build", run)
        return script.SwiftTestRun(filter=filter_, root=ROOT).execute(on_host=False), seen

    def test_no_filter_runs_every_chunk_in_order(self, monkeypatch: pytest.MonkeyPatch) -> None:
        _, seen = self.run_all(monkeypatch, None, [0] * len(script.SUITE_CHUNKS))
        assert [argv[-1] for argv in seen] == script.SUITE_CHUNKS

    def test_a_filter_runs_alone(self, monkeypatch: pytest.MonkeyPatch) -> None:
        _, seen = self.run_all(monkeypatch, "SidebarTreeTests", [0])
        assert [argv[-1] for argv in seen] == ["SidebarTreeTests"]

    def test_a_failing_chunk_fails_the_run_and_the_rest_still_run(self, monkeypatch: pytest.MonkeyPatch) -> None:
        code, seen = self.run_all(monkeypatch, None, [0, 1, 0, 0])
        assert code == 1 and len(seen) == len(script.SUITE_CHUNKS)

    def test_a_summary_comes_last_and_names_the_failed_chunk(self, monkeypatch: pytest.MonkeyPatch,
                                                              capsys: pytest.CaptureFixture[str]) -> None:
        self.run_all(monkeypatch, None, [1, 0, 0, 0])
        out = capsys.readouterr().out
        assert f"  {script.SUITE_CHUNKS[0]}: exit 1  FAILED" in out.split("chunks:")[-1]
        assert f"chunk 1/{len(script.SUITE_CHUNKS)}: {script.SUITE_CHUNKS[0]}" in out

    def test_a_stopped_run_reports_no_exit_code(self, monkeypatch: pytest.MonkeyPatch,
                                                capsys: pytest.CaptureFixture[str]) -> None:
        reports: list[str] = []

        class Sweep:
            def report(self, when: str, run: Any) -> None:
                reports.append(when)

        def stopped(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            raise KeyboardInterrupt

        monkeypatch.setattr(script, "run_build", stopped)
        monkeypatch.setattr(script.OrphanSweep, "from_host", classmethod(lambda cls, root: Sweep()))
        with pytest.raises(KeyboardInterrupt):
            script.SwiftTestRun(filter=None, root=ROOT).execute(on_host=True)
        assert "none: stopped" in reports[-1]

    def test_the_log_path_prints_first_and_holds_each_chunk(self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path,
                                                            capsys: pytest.CaptureFixture[str]) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(argv, 0, stdout="")

        monkeypatch.setattr(script, "run_build", run)
        script.SwiftTestRun(filter=None, root=tmp_path).execute(on_host=False)
        log = tmp_path / script.CHUNK_LOG
        assert capsys.readouterr().out.startswith(f"log of each chunk, as it runs: {log}\n")
        assert f"=== chunk {len(script.SUITE_CHUNKS)}/{len(script.SUITE_CHUNKS)}: {script.SUITE_CHUNKS[-1]}: exit 0" in log.read_text(encoding="utf-8")

    def test_chunks_get_a_limit_the_first_a_longer_one_and_a_filter_none(self, monkeypatch: pytest.MonkeyPatch) -> None:
        limits: list[float | None] = []

        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            limits.append(kwargs["timeout"])
            return subprocess.CompletedProcess(argv, 0, stdout="")

        monkeypatch.setattr(script, "run_build", run)
        script.SwiftTestRun(filter=None, root=ROOT).execute(on_host=False)
        script.SwiftTestRun(filter="X", root=ROOT).execute(on_host=False)
        assert limits == [script.FIRST_CHUNK_LIMIT, *[script.CHUNK_LIMIT] * (len(script.SUITE_CHUNKS) - 1), None]

    def test_a_timed_out_chunk_is_named_and_fails_the_run(self, monkeypatch: pytest.MonkeyPatch,
                                                          capsys: pytest.CaptureFixture[str]) -> None:
        code, _ = self.run_all(monkeypatch, None, [0, script.TIMED_OUT_CODE, 0, 0])
        out = capsys.readouterr().out
        assert code == script.TIMED_OUT_CODE
        assert f"{script.SUITE_CHUNKS[1]} TIMED OUT after" in out and "(TIMED OUT)" in out

    def test_the_chunks_cover_every_first_letter(self) -> None:
        import re
        for char in "ABCDEFGHIJKLMNOPQRSTUVWXYZ":
            assert any(re.search(chunk, f"Module.{char}x/test()") for chunk in script.SUITE_CHUNKS), char


class TestWarnings:
    WARNING: str = "/work/Sources/A.swift:12:5: warning: variable 'x' was never used"

    def printed(self, lines: list[str], capsys: pytest.CaptureFixture[str]) -> str:
        script.SwiftTestRun(filter=None, root=ROOT).print_result(0, lines, on_host=True)
        return capsys.readouterr().out

    def test_a_warning_the_tail_scrolled_past_is_listed_once_with_a_count(self, capsys: pytest.CaptureFixture[str]) -> None:
        lines = [f"line {number}" for number in range(400)]
        lines[4] = self.WARNING
        out = self.printed(lines, capsys)
        assert f"warnings (1):\n{self.WARNING}\n" in out
        assert out.count(self.WARNING) == 1
        assert "line 4\n" not in out and "line 399" in out

    def test_a_repeated_warning_is_listed_once_in_order(self, capsys: pytest.CaptureFixture[str]) -> None:
        other = "/work/Sources/B.swift:3:1: warning: initialization of immutable value 'y' was never used"
        out = self.printed([self.WARNING, other, self.WARNING, "Compiling", other], capsys)
        assert f"warnings (2):\n{self.WARNING}\n{other}\n" in out

    def test_a_warning_glued_to_other_text_still_counts(self, capsys: pytest.CaptureFixture[str]) -> None:
        glued = "[12/40] Compiling A.swift/x.swift:1:1:warning: deprecated"
        assert f"warnings (1):\n{glued}\n" in self.printed([glued], capsys)

    def test_no_warning_prints_no_block(self, capsys: pytest.CaptureFixture[str]) -> None:
        assert "warnings" not in self.printed(["Compiling", "✔ Test run passed"], capsys)

    def test_a_line_that_is_also_a_failure_is_shown_in_failures_only(self, capsys: pytest.CaptureFixture[str]) -> None:
        both = "/work/A.swift:1:1: error: cannot find 'z' in scope (warning: see note)"
        out = self.printed([both, self.WARNING], capsys)
        assert f"failures (1):\n{both}\n" in out and f"warnings (1):\n{self.WARNING}\n" in out
        assert out.count(both) == 2, "once in failures, once in the tail"

    def test_the_block_comes_after_the_failures_and_before_the_tail(self, capsys: pytest.CaptureFixture[str]) -> None:
        out = self.printed(["✘ Test aFails() failed", self.WARNING], capsys)
        assert out.index("failures (1):") < out.index("warnings (1):") < out.index("Test aFails() failed", out.index("warnings"))


class TestCheckout:
    def test_the_nearest_package_up_from_the_working_directory(self, tmp_path: Path) -> None:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        worktree = tmp_path / "worktrees" / "engineer-2"
        (worktree / "Sources").mkdir(parents=True)
        assert script.checkout_of(worktree / "Sources") == tmp_path
        (worktree / "Package.swift").write_text("", encoding="utf-8")
        assert script.checkout_of(worktree / "Sources") == worktree
        assert script.checkout_of(worktree) == worktree

    # not tmp_path: inside the sandbox it sits in the checkout's own tmp/, under a real Package.swift
    def test_no_package_up_the_tree_is_none(self) -> None:
        assert script.checkout_of(NOWHERE) is None

    # the checkout comes from MICA_CWD (173639); the rule itself is tested in test_worktree_checkout_macs.py
    @pytest.fixture(autouse=True)
    def workspace(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(script, "WORKSPACE_ROOT", tmp_path)

    def test_the_root_argument_wins(self, tmp_path: Path) -> None:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        (tmp_path / "worktrees" / "elsewhere").mkdir(parents=True)
        run = script.SwiftTestRun.from_argv(["--root", str(tmp_path / "worktrees" / "elsewhere"), *SLOT_ARGS], tmp_path)
        assert run.root == (tmp_path / "worktrees" / "elsewhere").resolve()

    def test_a_root_outside_main_and_worktrees_is_refused(self, tmp_path: Path) -> None:
        with pytest.raises(script.CheckoutError):
            script.SwiftTestRun.from_argv(["--root", str(tmp_path / "elsewhere"), *SLOT_ARGS], tmp_path)

    def test_the_working_directorys_checkout_by_default(self, tmp_path: Path) -> None:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        (tmp_path / "Tests").mkdir()
        assert script.SwiftTestRun.from_argv(SLOT_ARGS, tmp_path / "Tests").root == tmp_path

    def test_outside_the_microspace_is_refused_never_main(self) -> None:
        with pytest.raises(script.CheckoutError):
            script.SwiftTestRun.from_argv(SLOT_ARGS, NOWHERE)

    def test_the_item_and_its_priority(self, tmp_path: Path) -> None:
        run = script.SwiftTestRun.from_argv(SLOT_ARGS, tmp_path)
        assert (run.item, run.priority) == ("051737", "top")
        assert script.SwiftTestRun.from_argv(["--item", "none"], tmp_path).priority == "high"

    @pytest.mark.parametrize("argv", [[], ["--item", "051737"], ["--item", "x51737", "--priority", "top"]])
    def test_refuses_without_an_item_and_its_priority(self, tmp_path: Path, argv: list[str]) -> None:
        with pytest.raises(SystemExit):
            script.SwiftTestRun.from_argv(argv, tmp_path)


class TestRun:
    @pytest.fixture
    def sweeps(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> list[str]:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        monkeypatch.setattr(script, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.chdir(tmp_path)
        seen: list[str] = []
        monkeypatch.setattr(script.OrphanSweep, "report", lambda self, when, run: seen.append(when))
        monkeypatch.setattr(script, "list_processes", lambda: "")
        monkeypatch.setattr(script.signal, "signal", lambda signum, handler: None)
        monkeypatch.setattr(script, "is_sandboxed", lambda: False)
        return seen

    @pytest.fixture(autouse=True)
    def slots(self, monkeypatch: pytest.MonkeyPatch) -> list[tuple[str, str]]:
        held: list[tuple[str, str]] = []

        def around(self: Any, run: Any) -> int:
            held.append((self.item, self.priority))
            return run()

        monkeypatch.setattr(script.BuildSlot, "around", around)
        return held

    def test_outside_runs_the_outside_suite_and_sweeps_before_and_after(self, sweeps: list[str],
                                                                        monkeypatch: pytest.MonkeyPatch,
                                                                        capsys: pytest.CaptureFixture[str]) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            assert kwargs["env"][script.OUTSIDE_TESTS_VAR] == "1"
            assert kwargs["cwd"] == script.checkout_of(Path.cwd())
            return subprocess.CompletedProcess(argv, 1, stdout="Building\n✘ Test aFails() failed\nline 2")

        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setenv(script.OUTSIDE_VIA_VAR, script.OUTSIDE_VIA)
        monkeypatch.setattr(sys, "argv", ["swift-test", "--filter", "OutsideShellRevealTests", "--outside", "true", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 1
        out = capsys.readouterr().out
        assert "--filter OutsideShellRevealTests" in out and "failures (1):\n✘ Test aFails() failed" in out
        assert "with the outside tests" in out
        assert f"checkout: {Path.cwd()}" in out
        assert sweeps == ["before this run (left by an earlier one)", "after this run (exit code 1)"]

    @pytest.mark.parametrize("argv", [[], ["--outside", "false"]])
    def test_by_default_the_outside_suite_skips_and_the_host_is_swept(self, argv: list[str], sweeps: list[str],
                                                                      monkeypatch: pytest.MonkeyPatch,
                                                                      capsys: pytest.CaptureFixture[str]) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            assert script.OUTSIDE_TESTS_VAR not in kwargs["env"]
            return subprocess.CompletedProcess(argv, 0, stdout="✔ Test run passed")

        monkeypatch.setenv(script.OUTSIDE_TESTS_VAR, "1")
        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setattr(sys, "argv", ["swift-test", *argv, *SLOT_ARGS, "--local", "true"])
        assert script.main() == 0
        assert "the outside tests skipped (swift-test-outside runs them, with the human's approval)" in capsys.readouterr().out
        assert sweeps == ["before this run (left by an earlier one)", "after this run (exit code 0)"]

    def test_on_the_host_the_run_holds_a_build_slot(self, sweeps: list[str], slots: list[tuple[str, str]],
                                                    monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(script, "run_build", lambda argv, **kwargs: subprocess.CompletedProcess(argv, 0, stdout=""))
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 0
        assert slots == [("051737", "top")]

    def test_inside_the_sandbox_nothing_is_swept_or_claimed(self, sweeps: list[str], slots: list[tuple[str, str]],
                                                            monkeypatch: pytest.MonkeyPatch,
                                                            capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(script, "is_sandboxed", lambda: True)
        monkeypatch.setattr(script, "run_build", lambda argv, **kwargs: subprocess.CompletedProcess(argv, 0, stdout=""))
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 0
        assert sweeps == [] and slots == []
        assert capsys.readouterr().out.startswith("build slot: none claimed inside the sandbox (claim by hand)\n")

    def test_outside_inside_the_sandbox_is_refused(self, sweeps: list[str], monkeypatch: pytest.MonkeyPatch,
                                                   capsys: pytest.CaptureFixture[str]) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            raise AssertionError("swift test ran")

        monkeypatch.setattr(script, "is_sandboxed", lambda: True)
        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setenv(script.OUTSIDE_VIA_VAR, script.OUTSIDE_VIA)
        monkeypatch.setattr(sys, "argv", ["swift-test", "--outside", "true", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 2
        assert "the outside suite needs the host" in capsys.readouterr().out
        assert sweeps == []

    @pytest.mark.parametrize("value", [None, "", "1", "yes"])
    def test_outside_without_the_approving_script_is_refused_and_runs_nothing(
            self, value: str | None, sweeps: list[str], slots: list[tuple[str, str]],
            monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            raise AssertionError("swift test ran")

        monkeypatch.delenv(script.OUTSIDE_VIA_VAR, raising=False)
        if value is not None:
            monkeypatch.setenv(script.OUTSIDE_VIA_VAR, value)
        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setattr(sys, "argv", ["swift-test", "--outside", "true", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 2
        out = capsys.readouterr().out
        assert "swift-test-outside" in out and "the human" in out
        assert sweeps == [] and slots == []

    def test_the_approval_never_reaches_the_tests_or_a_default_run(self, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setenv(script.OUTSIDE_VIA_VAR, script.OUTSIDE_VIA)
        root = Path("/work/fx-macroscope")
        assert script.OUTSIDE_VIA_VAR not in script.SwiftTestRun(filter=None, root=root, outside=True).to_env()
        assert script.OUTSIDE_VIA_VAR not in script.SwiftTestRun(filter=None, root=root).to_env()

    def test_a_default_run_ignores_the_approval(self, sweeps: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            assert script.OUTSIDE_TESTS_VAR not in kwargs["env"]
            return subprocess.CompletedProcess(argv, 0, stdout="")

        monkeypatch.setenv(script.OUTSIDE_VIA_VAR, script.OUTSIDE_VIA)
        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 0

    def test_the_tool_no_longer_offers_outside(self) -> None:
        header = (REPORTED / "swift-test.py").read_text(encoding="utf-8").split("# ---")[1]
        assert "name:        outside" not in header and "outside: true" not in header

    def test_outside_must_be_true_or_false(self, sweeps: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["swift-test", "--outside", "yes", *SLOT_ARGS, "--local", "true"])
        with pytest.raises(SystemExit):
            script.main()
        assert sweeps == []

    def test_the_outside_env_sets_the_gate_and_the_default_env_drops_it(self, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setenv(script.OUTSIDE_TESTS_VAR, "1")
        monkeypatch.setenv("KEPT", "yes")
        root = Path("/work/fx-macroscope")
        assert script.SwiftTestRun(filter=None, root=root, outside=True).to_env()[script.OUTSIDE_TESTS_VAR] == "1"
        default = script.SwiftTestRun(filter=None, root=root).to_env()
        assert script.OUTSIDE_TESTS_VAR not in default
        assert default["KEPT"] == "yes"

    def test_a_stopped_run_still_sweeps(self, sweeps: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            raise SystemExit(143)

        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        with pytest.raises(SystemExit):
            script.main()
        assert sweeps[-1] == "after this run (exit code none: stopped)"

    def test_a_long_run_shows_its_tail(self, sweeps: list[str], monkeypatch: pytest.MonkeyPatch,
                                       capsys: pytest.CaptureFixture[str]) -> None:
        output = "\n".join(f"line {n}" for n in range(script.TAIL_LINES + 10))
        monkeypatch.setattr(script, "run_build", lambda argv, **kwargs: subprocess.CompletedProcess(argv, 0, stdout=output))
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 0
        out = capsys.readouterr().out
        assert f"(showing the last {script.TAIL_LINES} of {script.TAIL_LINES + 10} lines)" in out
        assert "line 9\n" not in out and f"line {script.TAIL_LINES + 9}" in out

    def test_refuses_without_a_package(self, sweeps: list[str], tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
        def run(argv: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
            raise AssertionError(f"swift test ran in {kwargs['cwd']}")

        (tmp_path / "Package.swift").unlink()
        monkeypatch.setattr(script, "checkout_of", lambda start: None)
        monkeypatch.setattr(script, "run_build", run)
        monkeypatch.setattr(sys, "argv", ["swift-test", *SLOT_ARGS, "--local", "true"])
        assert script.main() == 2
        assert sweeps == []

    @pytest.mark.parametrize("argv", [["--filter", "--rm"], ["--filter=--rm"]])
    def test_refuses_a_flag_as_filter(self, argv: list[str], sweeps: list[str], monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(sys, "argv", ["swift-test", *argv, *SLOT_ARGS, "--local", "true"])
        with pytest.raises(SystemExit):
            script.main()
        assert sweeps == []
