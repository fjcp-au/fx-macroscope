"""
Tests for the build slot of the heavy build scripts (.microspace/reported-scripts/_build_slot.py, 051737): the claim
and the free against a stub build-queue, the free on a failure and on a signal, a stopped build's whole tree stopped
before the free, and a claim held by hand left held.
Set BUILD_QUEUE_SCRIPT to a real build-queue program to run it against that too, in a scratch macrospace.
"""

from __future__ import annotations

import argparse
import json
import os
import signal
import subprocess
import sys
import threading
import time
from collections.abc import Callable
from dataclasses     import dataclass
from pathlib         import Path
from typing          import Any

import pytest

MICROSPACE: Path = Path(__file__).resolve().parents[2] / ".microspace"
REPORTED:   Path = Path(os.environ.get("REPORTED_SCRIPTS_DIR", MICROSPACE / "reported-scripts"))

if str(REPORTED) not in sys.path:
    sys.path.insert(0, str(REPORTED))

import _build_slot as slot  # noqa: E402

PID:   int       = 4242
CLAIM: list[str] = ["--command", "claim", "--item", "051737", "--size", "2", "--priority", "top", "--pid", str(PID)]
FREE:  list[str] = ["--command", "free"]
NOTE:  str       = "you already hold a claim for item 123456: "

STUB_SOURCE: str = """
import json, os, sys, time
from pathlib import Path
args    = sys.argv[1:]
command = args[args.index("--command") + 1].upper()
with Path(os.environ["STUB_LOG"]).open("a", encoding="utf-8") as log:
    log.write(json.dumps(args) + "\\n")
time.sleep(float(os.environ.get(f"STUB_{command}_SLEEP", "0")))
print(os.environ.get(f"STUB_{command}_OUT", ""), end="")
print(os.environ.get(f"STUB_{command}_ERR", ""), end="", file=sys.stderr)
sys.exit(int(os.environ.get(f"STUB_{command}_EXIT", "0")))
"""


def write_stub(path: Path, source: str) -> None:
    # build-queue is run as a program from PATH (fx-agentic-wow's bin/build-queue), so the stub is executable
    path.write_text(f"#!{sys.executable}\n{source}", encoding="utf-8")
    path.chmod(0o755)


@dataclass
class Stub:
    path:        Path
    log:         Path
    monkeypatch: pytest.MonkeyPatch

    def answer(self, command: str, out: str = "", err: str = "", code: int = 0, sleep: float = 0) -> None:
        for key, value in {"OUT": out, "ERR": err, "EXIT": str(code), "SLEEP": str(sleep)}.items():
            self.monkeypatch.setenv(f"STUB_{command.upper()}_{key}", value)

    def calls(self) -> list[list[str]]:
        return [json.loads(line) for line in self.log.read_text(encoding="utf-8").splitlines()] if self.log.is_file() else []

    def slot(self, item: str = "051737", priority: str = "top") -> Any:
        return slot.BuildSlot(item=item, priority=priority, size=slot.BUILD_SIZE, queue=slot.BuildQueue(self.path), pid=PID)


@pytest.fixture
def stub(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Stub:
    path = tmp_path / "build-queue"
    write_stub(path, STUB_SOURCE)
    log = tmp_path / "calls.jsonl"
    monkeypatch.setenv("STUB_LOG", str(log))
    stub = Stub(path, log, monkeypatch)
    stub.answer("claim", "go\n")
    return stub


def building(stub: Stub, code: int = 0) -> Callable[[], int]:
    """
    A build that checks the claim came before it and the free after it
    """
    def build() -> int:
        assert stub.calls() == [CLAIM]
        return code
    return build


def never() -> int:
    raise AssertionError("it built")


class TestChildFindsItsSiblingModules:
    def test_a_build_queue_importing_a_sibling_module_runs(self, stub: Stub) -> None:
        # the real build-queue does `from _candidate import ...`; python -I hides the script's folder
        (stub.path.parent / "_sibling.py").write_text("VALUE = 1\n", encoding="utf-8")
        write_stub(stub.path, "from _sibling import VALUE\n" + STUB_SOURCE)
        assert slot.BuildQueue(stub.path).call("claim", "--item", "051737").returncode == 0
        assert stub.calls()


class TestBuildQueueOnPath:
    def test_the_default_queue_is_the_program_on_path(self, stub: Stub, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setenv("PATH", str(stub.path.parent))
        assert slot.BuildQueue().call("claim", "--item", "051737").returncode == 0
        assert stub.calls()

    def test_a_program_missing_from_path_refuses_the_build(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                           capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setenv("PATH", str(tmp_path))
        queued = slot.BuildSlot(item="051737", priority="top", size=slot.BUILD_SIZE, pid=PID)
        assert queued.around(never) == slot.REFUSED_EXIT
        assert "build-queue is not installed (not on PATH)" in capsys.readouterr().out


class TestNoMovedFileComesBack:
    ROOT: Path = Path(__file__).resolve().parents[2]

    def test_nothing_refers_to_the_old_build_queue_copy(self) -> None:
        needle  = "safe-scripts/" + "build-queue"
        folders = (self.ROOT / ".microspace/reported-scripts", self.ROOT / ".microspace/safe-scripts",
                   self.ROOT / ".microspace/unsafe-scripts", self.ROOT / "scripts")
        hits    = [str(each) for folder in folders if folder.is_dir() for each in folder.rglob("*")
                   if each.is_file() and each.suffix in {".py", ""} and "__pycache__" not in each.parts
                   and needle in each.read_text(encoding="utf-8", errors="replace")]
        assert hits == []

    def test_no_local_copy_of_build_queue(self) -> None:
        copies = [str(each) for each in (self.ROOT / ".microspace").rglob("build-queue*")
                  if "mail" not in each.parts and "agents" not in each.parts]
        assert copies == []


class TestClaimAndFree:
    def test_claims_builds_then_frees(self, stub: Stub, capsys: pytest.CaptureFixture[str]) -> None:
        assert stub.slot().around(building(stub, 3)) == 3
        assert stub.calls() == [CLAIM, FREE]
        assert capsys.readouterr().out.splitlines() == ["build slot: go", "build slot: freed"]

    def test_a_claim_held_for_another_item_is_taken_and_freed(self, stub: Stub) -> None:
        stub.answer("claim", NOTE + "go\n")
        stub.slot().around(lambda: 0)
        assert stub.calls() == [CLAIM, FREE]

    def test_no_item_claims_as_none(self, stub: Stub) -> None:
        stub.slot(item="none", priority="high").around(lambda: 0)
        assert stub.calls()[0] == ["--command", "claim", "--item", "none", "--size", "2", "--priority", "high", "--pid", str(PID)]

    def test_a_test_run_claims_size_1(self, stub: Stub) -> None:
        slot.BuildSlot(item="051737", priority="top", size=slot.TEST_SIZE, queue=slot.BuildQueue(stub.path), pid=PID).around(lambda: 0)
        assert stub.calls()[0][:8] == ["--command", "claim", "--item", "051737", "--size", "1", "--priority", "top"]

    def test_the_run_label_is_passed_to_the_claim(self, stub: Stub) -> None:
        slot.BuildSlot(item="051737", priority="top", size=slot.BUILD_SIZE, queue=slot.BuildQueue(stub.path), pid=PID,
                       run="swift test").around(lambda: 0)
        assert stub.calls() == [[*CLAIM, "--run", "swift test"], FREE]

    def test_a_build_queue_without_run_is_claimed_again_without_the_label(self, stub: Stub) -> None:
        stub.answer("claim", err="error: unrecognized arguments: --run\n", code=2)
        sl = slot.BuildSlot(item="051737", priority="top", size=slot.BUILD_SIZE, queue=slot.BuildQueue(stub.path), pid=PID, run="swift test")
        sl.around(lambda: 0)
        assert stub.calls()[:2] == [[*CLAIM, "--run", "swift test"], CLAIM]

    def test_the_free_reports_what_it_granted(self, stub: Stub, capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("free", "granted isos/engineer (item 123456)\n")
        stub.slot().around(lambda: 0)
        assert capsys.readouterr().out.endswith("build slot: freed\ngranted isos/engineer (item 123456)\n")

    def test_frees_after_a_failure(self, stub: Stub) -> None:
        def build() -> int:
            raise RuntimeError("the build broke")

        with pytest.raises(RuntimeError):
            stub.slot().around(build)
        assert stub.calls() == [CLAIM, FREE]

    @pytest.mark.parametrize("signum", [signal.SIGTERM, signal.SIGINT])
    def test_frees_on_a_signal(self, stub: Stub, signum: signal.Signals) -> None:
        before = {each: signal.getsignal(each) for each in slot.SIGNALS}

        def build() -> int:
            os.kill(os.getpid(), signum)
            raise AssertionError("the build went on after the signal")

        with pytest.raises(SystemExit) as stopped:
            stub.slot().around(build)
        assert stopped.value.code == 128 + signum
        assert stub.calls() == [CLAIM, FREE]
        assert {each: signal.getsignal(each) for each in slot.SIGNALS} == before

    def test_signals_are_ignored_while_freeing(self) -> None:
        with slot.signals_exit(), slot.signals_ignored():
            os.kill(os.getpid(), signal.SIGTERM)
            os.kill(os.getpid(), signal.SIGINT)

    def test_a_free_that_cannot_run_keeps_the_builds_exit_code(self, stub: Stub,
                                                               capsys: pytest.CaptureFixture[str]) -> None:
        def build() -> int:
            stub.path.unlink()
            return 3

        assert stub.slot().around(build) == 3
        assert "build slot: not freed (build-queue is not installed (" in capsys.readouterr().out


class TestStoppingTheBuild:
    """
    A stopped build is stopped with everything it started before the slot is freed; ps is a stand-in that lists
    the table the build writes, since the sandbox refuses the real one
    """
    @pytest.fixture
    def table(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
        table = tmp_path / "ps-table"
        monkeypatch.setattr(slot, "PS", ["/bin/cat", str(table)])
        return table

    @staticmethod
    def grandchild_build(table: Path, trap: str = "") -> list[str]:
        """
        A build (sh) that starts a grandchild (sleep), writes their ancestry for the stand-in ps, then waits
        """
        return ["/bin/sh", "-c", f'{trap}sleep 30 & echo "$$ $PPID" > "$0.tmp"; echo "$! $$" >> "$0.tmp"; '
                                  f'mv "$0.tmp" "$0"; wait', str(table)]

    @staticmethod
    def stop_once_started(table: Path, signum: signal.Signals = signal.SIGTERM) -> None:
        def send() -> None:
            while not table.is_file():
                time.sleep(0.01)
            os.kill(os.getpid(), signum)
        threading.Thread(target=send, daemon=True).start()

    @staticmethod
    def grandchild(table: Path) -> int:
        return int(table.read_text(encoding="utf-8").splitlines()[1].split()[0])

    @pytest.mark.parametrize("signum", [signal.SIGTERM, signal.SIGINT])
    def test_a_stop_ends_the_grandchild_before_the_free(self, stub: Stub, table: Path, tmp_path: Path,
                                                         monkeypatch: pytest.MonkeyPatch, signum: signal.Signals) -> None:
        running_at_free: list[bool] = []
        free = slot.BuildSlot.free

        def watched_free(self: Any) -> None:
            running_at_free.append(slot.is_running(TestStoppingTheBuild.grandchild(table)))
            free(self)

        monkeypatch.setattr(slot.BuildSlot, "free", watched_free)
        self.stop_once_started(table, signum)
        with pytest.raises(SystemExit) as stopped:
            stub.slot().around(lambda: slot.run_build(self.grandchild_build(table), cwd=tmp_path, tail_lines=5).returncode)
        assert stopped.value.code == 128 + signum
        assert running_at_free == [False]
        assert stub.calls() == [CLAIM, FREE]

    def test_what_ignores_sigterm_is_killed_after_the_grace(self, table: Path, tmp_path: Path,
                                                             monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(slot, "STOP_GRACE", 0.2)
        self.stop_once_started(table)
        with slot.signals_exit(), pytest.raises(SystemExit):
            slot.run_build(self.grandchild_build(table, trap="trap '' TERM; "), cwd=tmp_path, tail_lines=5)
        assert not slot.is_running(self.grandchild(table))

    def test_a_build_that_ends_returns_its_output_and_code(self, tmp_path: Path) -> None:
        done = slot.run_build(["/bin/sh", "-c", "echo out; echo err >&2; exit 3"], cwd=tmp_path, tail_lines=5, env={"PATH": "/bin"})
        assert (done.returncode, done.stdout) == (3, "out\nerr\n")

    def test_a_build_logs_its_output_as_it_arrives(self, tmp_path: Path) -> None:
        log = tmp_path / "build.log"
        slot.run_build(["/bin/sh", "-c", "echo one; echo two"], cwd=tmp_path, tail_lines=5, env={"PATH": "/bin"}, log=log)
        assert log.read_text(encoding="utf-8") == "one\ntwo\n"

    def test_a_build_past_its_timeout_is_stopped_and_says_so(self, tmp_path: Path) -> None:
        log   = tmp_path / "build.log"
        start = time.monotonic()
        done  = slot.run_build(["/bin/sh", "-c", "echo begun; exec sleep 30"], cwd=tmp_path, tail_lines=5,
                               env={"PATH": "/bin"}, timeout=1.0, log=log)
        assert done.returncode == slot.TIMED_OUT_CODE and "begun" in done.stdout
        assert "begun" in log.read_text(encoding="utf-8")
        assert time.monotonic() - start < 20

    @pytest.mark.parametrize("holder", ["", "sleep 3 & "])
    def test_a_stopped_build_prints_the_last_lines_it_wrote(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                            capsys: pytest.CaptureFixture[str], holder: str) -> None:
        # an empty process table: a surviving child holds the pipe, and the drain must still end in time
        monkeypatch.setattr(slot, "PS", ["/usr/bin/false"])
        started = tmp_path / "started"
        script  = f'for n in 1 2 3 4; do echo line $n; done; {holder}: > "$0"; wait; sleep 30'
        self.stop_once_started(started)
        began = time.monotonic()
        with slot.signals_exit(), pytest.raises(SystemExit):
            slot.run_build(["/bin/sh", "-c", script, str(started)], cwd=tmp_path, tail_lines=2)
        assert capsys.readouterr().out == "build stopped: the last 2 of 4 output lines\nline 3\nline 4\n"
        assert time.monotonic() - began < slot.MICA_KILL_GRACE

    def test_the_process_table_from_ps(self, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setattr(slot, "PS", ["/usr/bin/printf", "  12     1\n  13    12\nnot a line\n 7\n"])
        assert slot.process_table() == {12: 1, 13: 12}

    @pytest.mark.parametrize("ps", [["/nonexistent/ps"], ["/usr/bin/false"], ["/bin/sleep", "5"]])
    def test_no_ps_is_an_empty_table(self, monkeypatch: pytest.MonkeyPatch, ps: list[str]) -> None:
        monkeypatch.setattr(slot, "PS", ps)
        monkeypatch.setattr(slot, "PS_TIMEOUT", 0.1)
        assert slot.process_table() == {}

    def test_the_stop_fits_inside_micas_kill_grace(self) -> None:
        assert slot.PS_TIMEOUT + slot.STOP_GRACE + slot.DRAIN < slot.MICA_KILL_GRACE - 0.5

    def test_descendants_however_deep(self) -> None:
        parents = {10: 1, 11: 10, 12: 11, 13: 10, 20: 1, 10_000: 13}
        assert sorted(slot.descendants_of(10, parents)) == [11, 12, 13, 10_000]
        assert slot.descendants_of(99, parents) == []

    def test_a_process_gone_or_not_ours_is_no_error(self) -> None:
        slot.signal_all([99_999_999], signal.SIGTERM)
        assert not slot.is_running(99_999_999)
        slot.signal_all([1], signal.SIGTERM)
        assert slot.is_running(1)


class TestAHandClaim:
    @pytest.mark.parametrize("note", ["", NOTE, "you already hold a claim for item 123456,654321: "])
    def test_is_used_and_left_held(self, stub: Stub, note: str, capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("claim", f"{note}go (your hand claim)\n")
        assert stub.slot().around(lambda: 0) == 0
        assert stub.calls() == [CLAIM]
        assert capsys.readouterr().out == f"build slot: {note}go (your hand claim), left held\n"


class TestNotEnforced:
    def test_builds_and_frees_the_recorded_claim(self, stub: Stub, capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("claim", "go (the build queue is not enforced yet)\n")
        assert stub.slot().around(lambda: 0) == 0
        assert stub.calls() == [CLAIM, FREE]
        assert capsys.readouterr().out.startswith("build slot: go (the build queue is not enforced yet)\nbuild slot: freed")


class TestRefusals:
    @pytest.mark.parametrize("answer", [
        "waiting (1 ahead): end your turn: mail wakes you when your slot is free\n",
        "waiting: held at the entrance (closed at low); end your turn\n",
        NOTE + "waiting (0 ahead): end your turn\n",
    ])
    def test_a_waiting_claim_builds_nothing(self, stub: Stub, answer: str, capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("claim", answer)
        assert stub.slot().around(never) == slot.WAITING_EXIT
        assert stub.calls() == [CLAIM]
        out = capsys.readouterr().out
        assert out.startswith(f"build slot: {answer.strip()}\nnothing built: run again when mail says the slot is free")

    @pytest.mark.parametrize(("out", "err", "code"), [
        ("", "ERROR: unknown priority urgent\n", 1),
        ("ERROR: something new\n", "", 0),
        ("go along\n", "", 0),
        ("waiting (0 ahead): end your turn\n", "ERROR: could not mail isos/engineer\n", 1),
    ])
    def test_an_error_is_not_waiting_and_builds_nothing(self, stub: Stub, out: str, err: str, code: int,
                                                        capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("claim", out, err=err, code=code)
        assert stub.slot().around(never) == slot.REFUSED_EXIT
        assert stub.calls() == [CLAIM]
        printed = capsys.readouterr().out
        assert f"build-queue claim failed (exit code {code}), nothing built: " in printed
        assert "run again when mail" not in printed

    def test_a_go_beside_an_error_builds_nothing_and_frees_the_claim(self, stub: Stub,
                                                                     capsys: pytest.CaptureFixture[str]) -> None:
        stub.answer("claim", "go\n", err="ERROR: could not mail isos/engineer\n", code=1)
        assert stub.slot().around(never) == slot.REFUSED_EXIT
        assert stub.calls() == [CLAIM, FREE]
        assert "ERROR: could not mail isos/engineer" in capsys.readouterr().out

    def test_not_installed_builds_nothing(self, stub: Stub, capsys: pytest.CaptureFixture[str]) -> None:
        stub.path.unlink()
        assert stub.slot().around(never) == slot.REFUSED_EXIT
        assert f"build-queue is not installed ({stub.path}): no build slot claimed, nothing built" in capsys.readouterr().out

    def test_a_claim_that_hangs_builds_nothing(self, stub: Stub, monkeypatch: pytest.MonkeyPatch,
                                               capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(slot, "QUEUE_TIMEOUT", 0.2)
        stub.answer("claim", "go\n", sleep=5)
        assert stub.slot().around(never) == slot.REFUSED_EXIT
        assert "build slot: build-queue claim failed, nothing built: Command" in capsys.readouterr().out


class TestReplies:
    @pytest.mark.parametrize(("status", "reply"), [
        ("go",                                              slot.Reply.OWN),
        (NOTE + "go",                                       slot.Reply.OWN),
        ("go (your hand claim)",                            slot.Reply.HAND),
        (NOTE + "go (your hand claim)",                     slot.Reply.HAND),
        ("go (the build queue is not enforced yet)",        slot.Reply.UNENFORCED),
        ("waiting (2 ahead): end your turn",                slot.Reply.WAITING),
        ("",                                                slot.Reply.UNKNOWN),
        ("gone",                                            slot.Reply.UNKNOWN),
        ("ERROR: waiting",                                  slot.Reply.UNKNOWN),
    ])
    def test_each_reply_is_read(self, status: str, reply: Any) -> None:
        assert slot.Reply.from_status(status) is reply


class TestArguments:
    @staticmethod
    def parse(argv: list[str]) -> tuple[str, str]:
        parser = argparse.ArgumentParser()
        slot.add_slot_arguments(parser)
        args = parser.parse_args(argv)
        return args.item, slot.checked_priority(parser, args)

    def test_an_item_and_its_priority(self) -> None:
        assert self.parse(["--item", "051737", "--priority", "immediate"]) == ("051737", "immediate")

    @pytest.mark.parametrize("items", ["051737,091124", "051737,091124,160928"])
    def test_several_items_comma_separated(self, items: str) -> None:
        assert self.parse(["--item", items, "--priority", "top"]) == (items, "top")

    @pytest.mark.parametrize("argv", [["--item", "none"], ["--item", "none", "--priority", "low"]])
    def test_no_item_ranks_high(self, argv: list[str]) -> None:
        assert self.parse(argv) == ("none", "high")

    @pytest.mark.parametrize("argv", [
        [],                                              # no item
        ["--item", "051737"],                            # no priority
        ["--item", "51737", "--priority", "top"],        # not six digits
        ["--item", "0517370", "--priority", "top"],
        ["--item", "--rm", "--priority", "top"],
        ["--item", "051737, 091124", "--priority", "top"],  # a space in the list
        ["--item", "051737,", "--priority", "top"],         # an empty entry
        ["--item", ",051737", "--priority", "top"],
        ["--item", "051737,,091124", "--priority", "top"],
        ["--item", "051737,9112", "--priority", "top"],     # one entry not six digits
        ["--item", "051737,none", "--priority", "top"],     # none only alone
        ["--item", "051737", "--priority", "urgent"],    # not a priority
    ])
    def test_refuses(self, argv: list[str]) -> None:
        with pytest.raises(SystemExit):
            self.parse(argv)


REAL_QUEUE: str | None = os.environ.get("BUILD_QUEUE_SCRIPT")


@pytest.mark.skipif(REAL_QUEUE is None, reason="BUILD_QUEUE_SCRIPT names no real build-queue")
class TestTheRealQueue:
    @pytest.fixture
    def claims(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Callable[[], list[dict[str, Any]]]:
        (tmp_path / ".macrospace/queues").mkdir(parents=True)
        (tmp_path / ".macrospace/queues/build-queue.toml").write_text("enforce = true\n", encoding="utf-8")
        (tmp_path / "fx-macroscope").mkdir()
        (tmp_path / "home/.config/fx-agents").mkdir(parents=True)
        (tmp_path / "home/.config/fx-agents/macrospace.toml").write_text(
            f'[build-queue]\nhome = "{tmp_path / ".macrospace"}"\n', encoding="utf-8")
        monkeypatch.setenv("HOME", str(tmp_path / "home"))
        monkeypatch.setenv("MICA_MICROSPACE_ROOT", str(tmp_path / "fx-macroscope"))
        monkeypatch.setenv("MICA_AGENT", "2026-12-06-000450+0800-engineer")
        builds = tmp_path / ".macrospace/queues/builds.json"
        return lambda: json.loads(builds.read_text(encoding="utf-8"))["claims"] if builds.is_file() else []

    @staticmethod
    def real_slot() -> Any:
        assert REAL_QUEUE is not None
        return slot.BuildSlot(item="051737", priority="top", size=slot.BUILD_SIZE, queue=slot.BuildQueue(Path(REAL_QUEUE)))

    def test_holds_the_slot_while_it_builds(self, claims: Callable[[], list[dict[str, Any]]]) -> None:
        def build() -> int:
            assert [(each["pid"], each["size"], each["state"]) for each in claims()] == [(os.getpid(), 2, "held")]
            return 0

        assert self.real_slot().around(build) == 0
        assert claims() == []

    def test_leaves_a_hand_claim_held(self, claims: Callable[[], list[dict[str, Any]]],
                                      capsys: pytest.CaptureFixture[str]) -> None:
        assert REAL_QUEUE is not None
        subprocess.run([REAL_QUEUE, "--command", "claim", "--item", "051737", "--priority", "top",
                        "--minutes", "45"], check=True, capture_output=True)
        assert self.real_slot().around(lambda: 0) == 0
        assert [(each["pid"], each["state"], each["minutes"]) for each in claims()] == [(None, "held", 45)]
        assert "go (your hand claim), left held" in capsys.readouterr().out

    def test_unenforced_claim_is_freed(self, claims: Callable[[], list[dict[str, Any]]], tmp_path: Path) -> None:
        (tmp_path / ".macrospace/queues/build-queue.toml").write_text("", encoding="utf-8")
        assert self.real_slot().around(lambda: 0) == 0
        assert claims() == []


class TestSentBack:
    def test_the_item_comes_from_the_agent_name_never_from_its_stamp(self, stub: Stub, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setenv("MICA_AGENT", "2026-12-30-144146+1100-bli-034137-engineer")
        assert slot.SentBack.from_environment(slot.BuildQueue(stub.path)).item == "034137"
        monkeypatch.setenv("MICA_AGENT", "2026-12-30-144146+1100-lead-eng")
        assert slot.SentBack.from_environment(slot.BuildQueue(stub.path)).item is None

    def test_an_agent_with_no_item_is_never_asked_about(self, stub: Stub) -> None:
        assert not slot.SentBack(since="t", item=None, queue=slot.BuildQueue(stub.path))()
        assert stub.calls() == []

    def test_a_yes_from_the_queue_is_a_send_back(self, stub: Stub) -> None:
        stub.answer("sent-back", "yes\n")
        asked = slot.SentBack(since="2026-12-30T14:00:00+11:00", item="034137", queue=slot.BuildQueue(stub.path))
        assert asked()
        assert stub.calls() == [["--command", "sent-back", "--item", "034137", "--since", "2026-12-30T14:00:00+11:00"]]

    @pytest.mark.parametrize(("out", "code"), [("no\n", 0), ("yes\n", 1), ("", 0)])
    def test_anything_but_a_clean_yes_is_no(self, stub: Stub, out: str, code: int) -> None:
        stub.answer("sent-back", out, code=code)
        assert not slot.SentBack(since="t", item="034137", queue=slot.BuildQueue(stub.path))()

    def test_a_missing_build_queue_is_no(self, tmp_path: Path) -> None:
        assert not slot.SentBack(since="t", item="034137", queue=slot.BuildQueue(tmp_path / "none"))()

    def test_a_run_is_stopped_with_its_whole_tree_when_the_item_is_sent_back(self, tmp_path: Path) -> None:
        answers = iter([False, True])
        done    = slot.run_build(["/bin/sh", "-c", "echo begun; exec sleep 30"], cwd=tmp_path, tail_lines=5,
                                 stop_when=lambda: next(answers), check_every=0.05)
        assert done.returncode == slot.SENT_BACK_CODE
        assert "begun" in done.stdout

    def test_a_run_nobody_sent_back_ends_by_itself(self, tmp_path: Path) -> None:
        done = slot.run_build(["/bin/sh", "-c", "exit 3"], cwd=tmp_path, tail_lines=5, stop_when=lambda: False, check_every=0.05)
        assert done.returncode == 3

    def test_the_claim_is_freed_after_the_stop(self, stub: Stub, tmp_path: Path) -> None:
        code = stub.slot().around(lambda: slot.run_build(["/bin/sh", "-c", "exec sleep 30"], cwd=tmp_path, tail_lines=5,
                                                          stop_when=lambda: True, check_every=0.01).returncode)
        assert code == slot.SENT_BACK_CODE
        assert stub.calls()[-1] == FREE

    def test_a_hand_claim_is_freed_after_a_send_back_stop(self, stub: Stub, tmp_path: Path) -> None:
        stub.answer("claim", "go (your hand claim)\n")
        stub.answer("sent-back", "yes\n")
        asked = slot.SentBack(since="t", item="051737", queue=slot.BuildQueue(stub.path))
        held  = stub.slot()
        held.sent_back = asked
        held.around(lambda: slot.run_build(["/bin/sh", "-c", "exec sleep 30"], cwd=tmp_path, tail_lines=5,
                                           stop_when=asked, check_every=0.01).returncode)
        assert asked.fired
        assert stub.calls()[-1] == FREE

    def test_a_hand_claim_stays_held_when_nothing_was_sent_back(self, stub: Stub, tmp_path: Path) -> None:
        stub.answer("claim", "go (your hand claim)\n")
        stub.answer("sent-back", "no\n")
        asked = slot.SentBack(since="t", item="051737", queue=slot.BuildQueue(stub.path))
        held  = stub.slot()
        held.sent_back = asked
        held.around(lambda: slot.run_build(["/bin/sh", "-c", "exit 3"], cwd=tmp_path, tail_lines=5,
                                           stop_when=asked, check_every=0.01).returncode)
        assert not asked.fired
        assert FREE not in stub.calls()

    def test_a_build_that_exits_with_the_send_back_code_itself_is_not_a_send_back(self, tmp_path: Path) -> None:
        asked = slot.SentBack(since="t", item=None)
        done  = slot.run_build(["/bin/sh", "-c", f"exit {slot.SENT_BACK_CODE}"], cwd=tmp_path, tail_lines=5, stop_when=asked)
        assert done.returncode == slot.SENT_BACK_CODE
        assert not asked.fired
