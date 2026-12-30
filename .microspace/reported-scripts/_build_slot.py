"""
A heavy build script's build slot: claimed from the macrospace's build queue (fx-microskills' build-queue)
before the build, and freed after it, on a failure, a SIGTERM or a SIGINT too, once the build and everything it
started have stopped; a claim held by hand is left held.
"""

from __future__ import annotations

import argparse
import os
import re
import selectors
import shutil
import signal
import subprocess
import sys
import time
from collections.abc import Callable, Iterator
from contextlib      import contextmanager
from dataclasses     import dataclass, field
from datetime        import datetime
from enum            import Enum
from pathlib         import Path
from types           import FrameType
from typing          import Self

type ItemID   = str
type Priority = str
type PID      = int
type Seconds  = float
type SlotSize = int

PRIORITIES:    tuple[Priority, ...]       = ("immediate", "top", "high", "medium", "low", "none")
NO_ITEM:       ItemID                     = "none"
NO_ITEM_RANK:  Priority                   = "high"
ITEM:          re.Pattern[str]            = re.compile(rf"\d{{6}}(,\d{{6}})*|{NO_ITEM}")
BUILD_SIZE:    SlotSize                   = 2
TEST_SIZE:     SlotSize                   = 1
QUEUE_TIMEOUT: Seconds                    = 90
REFUSED_EXIT:  int                        = 2
# sysexits' EX_TEMPFAIL: run again once mail says the slot is free
WAITING_EXIT:  int                        = 75
SIGNALS:       tuple[signal.Signals, ...] = (signal.SIGTERM, signal.SIGINT)
PS:            list[str]                  = ["/bin/ps", "-axo", "pid=,ppid="]
# MICA's KILL_GRACE (fx-microprotocol spawn.rs): from its SIGTERM to the script's group to its SIGKILL
MICA_KILL_GRACE: Seconds                  = 3
# together they must stay under MICA_KILL_GRACE, so the build is stopped and the slot freed before the SIGKILL;
# DRAIN is the read of what the build had written, once it is stopped: a child still holding the pipe must not hold us
PS_TIMEOUT:    Seconds                    = 0.5
STOP_GRACE:    Seconds                    = 1.5
DRAIN:         Seconds                    = 0.3
POLL:          Seconds                    = 0.05
CHUNK:         int                        = 65536

# build-queue's claim replies (fx-microskills c12a3ba): the one place they are read
GO_REPLIES:    dict[str, str]             = {"go":                                       "own",
                                             "go (your hand claim)":                     "hand",
                                             "go (the build queue is not enforced yet)": "unenforced"}
WAITING_REPLY: str                        = "waiting"
HELD_NOTE:     re.Pattern[str]            = re.compile(r"^you already hold a claim for item \S+: ")


def add_slot_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--item",     required=True, type=item_arg)
    parser.add_argument("--priority", choices=PRIORITIES, default=None)


def item_arg(value: str) -> ItemID:
    if not ITEM.fullmatch(value):
        raise argparse.ArgumentTypeError(f"expected a 6-digit backlog item id, several joined by commas with no spaces, or {NO_ITEM}; got {value!r}")
    return value


def checked_priority(parser: argparse.ArgumentParser, args: argparse.Namespace) -> Priority:
    if args.item == NO_ITEM:
        return NO_ITEM_RANK
    if args.priority is None:
        parser.error("--priority is needed with an item: the item's priority")
    return args.priority


class SlotRefused(Exception):
    def __init__(self, message: str, code: int) -> None:
        super().__init__(message)
        self.code = code


class Reply(Enum):
    OWN        = "own"         # this run's own claim: freed at the end
    HAND       = "hand"        # the agent's claim held by hand: used, and left held
    UNENFORCED = "unenforced"  # still recorded (never made to wait): freed at the end like an own claim
    WAITING    = "waiting"
    UNKNOWN    = "unknown"

    @classmethod
    def from_status(cls, status: str) -> Self:
        """
        The claim's reply, after any note that the agent already holds a claim for another item
        """
        reply = HELD_NOTE.sub("", status)
        if reply in GO_REPLIES:
            return cls(GO_REPLIES[reply])
        return cls.WAITING if reply.startswith(WAITING_REPLY) else cls.UNKNOWN


@dataclass
class BuildQueue:
    # None: the `build-queue` program on PATH (fx-agentic-wow's bin/build-queue)
    path: Path | None = None

    def program(self) -> Path:
        found = self.path if self.path is not None else shutil.which("build-queue")
        if found is None or not Path(found).is_file():
            raise SlotRefused(f"build-queue is not installed ({found or 'not on PATH'}): no build slot claimed, nothing built",
                              REFUSED_EXIT)
        return Path(found)

    def call(self, command: str, *options: str) -> subprocess.CompletedProcess[str]:
        program = self.program()
        try:
            return subprocess.run([str(program), "--command", command, *options],
                                  capture_output=True, text=True, errors="replace", timeout=QUEUE_TIMEOUT)
        except (OSError, subprocess.TimeoutExpired) as error:
            raise SlotRefused(f"build-queue {command} failed, nothing built: {error}", REFUSED_EXIT) from None


@dataclass
class BuildSlot:
    item:     ItemID
    priority: Priority
    # 1 for a test run, 2 for a build (073429)
    size:     SlotSize
    queue:    BuildQueue = field(default_factory=BuildQueue)
    pid:      PID        = field(default_factory=os.getpid)
    # the command the build runs, recorded beside the item in the queue's slot log
    run:      str        = ""
    # true only for this run's own claim: a claim held by hand is used, and left held
    claimed:  bool       = False
    # when it says yes, the slot is freed even if it is a claim held by hand: the cancel path frees it on purpose
    sent_back: SentBack | None = None

    def around(self, build: Callable[[], int]) -> int:
        """
        Claim the slot, build, and free it; a claim that waits, or fails, builds nothing
        """
        with signals_exit():
            try:
                try:
                    self.claim()
                except SlotRefused as refusal:
                    print(f"build slot: {refusal}")
                    return refusal.code
                return build()
            finally:
                with signals_ignored():
                    self.free()

    def claim(self) -> None:
        options = ["--item", self.item, "--size", str(self.size), "--priority", self.priority, "--pid", str(self.pid)]
        result  = self.queue.call("claim", *options, *(["--run", self.run] if self.run else []))
        # an older build-queue has no --run: the label is only a note, so claim again without it (131447)
        if self.run and result.returncode != 0 and "--run" in result.stderr + result.stdout:
            result = self.queue.call("claim", *options)
        status = first_line(result.stdout)
        reply  = Reply.from_status(status)
        # set before any refusal, so a claim recorded alongside an error is still freed
        self.claimed = reply in (Reply.OWN, Reply.UNENFORCED)
        if result.returncode != 0 or reply is Reply.UNKNOWN:
            raise SlotRefused(f"build-queue claim failed (exit code {result.returncode}), nothing built: "
                              f"{(result.stderr + result.stdout).strip()}", REFUSED_EXIT)
        if reply is Reply.WAITING:
            raise SlotRefused(f"{status}\nnothing built: run again when mail says the slot is free", WAITING_EXIT)
        print(f"build slot: {status}" + (", left held" if reply is Reply.HAND else ""))

    def free(self) -> None:
        if not self.claimed and not (self.sent_back and self.sent_back.fired):
            return
        try:
            result = self.queue.call("free")
        except SlotRefused as refusal:
            print(f"build slot: not freed ({refusal}); it is dropped once this process is gone")
            return
        self.claimed = False
        print("\n".join(["build slot: freed", *(line for line in (result.stdout + result.stderr).splitlines() if line)]))


TIMED_OUT_CODE: int = 124
# a run stopped because its item was sent back (034137); never a test result
SENT_BACK_CODE: int = 3
SENT_BACK_NOTE: str = "item was sent back: run cancelled, nothing to rerun"
SENT_BACK_POLL: Seconds = 15
AGENT_ITEM:    re.Pattern[str] = re.compile(r"bli-(\d{6})-")


@dataclass
class SentBack:
    """
    Asks build-queue whether this agent's item was sent back since the run started; the one place the answer is read.
    A lead or coordinator (no bli-ID- in its name) is never sent back
    """
    since: str
    item:  ItemID | None
    queue: BuildQueue = field(default_factory=BuildQueue)
    # set on the first yes: a stopped run's code can't say it, since a build may exit with SENT_BACK_CODE itself
    fired: bool       = False

    @classmethod
    def from_environment(cls, queue: BuildQueue | None = None) -> Self:
        found = AGENT_ITEM.search(os.environ.get("MICA_AGENT", ""))
        since = datetime.now().astimezone().isoformat(timespec="seconds")
        return cls(since=since, item=found.group(1) if found else None, queue=queue or BuildQueue())

    def __call__(self, since: str | None = None) -> bool:
        if self.item is None:
            return False
        try:
            result = self.queue.call("sent-back", "--item", self.item, "--since", since or self.since)
        except SlotRefused:
            return False
        self.fired = self.fired or (result.returncode == 0 and first_line(result.stdout).lower() == "yes")
        return self.fired


def run_build(argv: list[str], cwd: Path, tail_lines: int,
              env: dict[str, str] | None = None, timeout: float | None = None,
              log: Path | None = None, stop_when: Callable[[], bool] | None = None,
              check_every: Seconds = SENT_BACK_POLL) -> subprocess.CompletedProcess[str]:
    """
    Run a build, its output captured; stopped, it is stopped with everything it started, before the slot is freed,
    and the last tail_lines lines it wrote are printed, so a killed run still shows where it was.
    With a log, every chunk of output is appended to it as it arrives; past a timeout (seconds) the build is stopped
    the same way and the result's exit code is TIMED_OUT_CODE.
    With stop_when, it is asked every check_every seconds, and a yes stops the build the same way, with SENT_BACK_CODE
    """
    chunks: list[bytes] = []
    deadline  = None if timeout is None else time.monotonic() + timeout
    timed_out = False
    sent_back = False
    next_check = time.monotonic() + check_every
    # in the caller's process group, never a new one: the toolbox's own kill of the group must still reach the build
    with subprocess.Popen(argv, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as build, \
            selectors.DefaultSelector() as ready:
        assert build.stdout is not None
        fd = build.stdout.fileno()
        ready.register(fd, selectors.EVENT_READ)
        logged = log.open("ab") if log else None
        try:
            while True:
                left = None if deadline is None else deadline - time.monotonic()
                if left is not None and left <= 0:
                    timed_out = True
                    break
                if stop_when and time.monotonic() >= next_check:
                    next_check = time.monotonic() + check_every
                    if stop_when():
                        sent_back = True
                        break
                if not ready.select(check_every if left is None else min(left, check_every)):
                    continue
                if not (chunk := os.read(fd, CHUNK)):
                    break
                chunks.append(chunk)
                if logged:
                    logged.write(chunk)
                    logged.flush()
            if timed_out or sent_back:
                with signals_ignored():
                    BuildTree.from_host(build).stop()
                    chunks.extend(drain(fd))
            else:
                build.wait()
        except BaseException:
            with signals_ignored():
                BuildTree.from_host(build).stop()
                chunks.extend(drain(fd))
            print_tail(decoded(chunks), tail_lines)
            raise
        finally:
            if logged:
                logged.close()
    return subprocess.CompletedProcess(argv, SENT_BACK_CODE if sent_back else TIMED_OUT_CODE if timed_out else build.returncode,
                                       decoded(chunks))


def decoded(chunks: list[bytes]) -> str:
    return b"".join(chunks).decode(errors="replace")


def drain(fd: int) -> list[bytes]:
    """
    What is left in the pipe, until its end or DRAIN: a surviving child may hold it open until the SIGKILL
    """
    chunks: list[bytes] = []
    deadline = time.monotonic() + DRAIN
    with selectors.DefaultSelector() as ready:
        ready.register(fd, selectors.EVENT_READ)
        while (left := deadline - time.monotonic()) > 0 and ready.select(left):
            try:
                chunk = os.read(fd, CHUNK)
            except OSError:
                break
            if not chunk:
                break
            chunks.append(chunk)
    return chunks


def print_tail(output: str, tail_lines: int) -> None:
    lines = output.splitlines()
    print(f"build stopped: the last {min(tail_lines, len(lines))} of {len(lines)} output lines", flush=True)
    print("\n".join(lines[-tail_lines:]), flush=True)


@dataclass
class BuildTree:
    """
    A build and every process below it, found by ancestry while the build still holds them: a kill of the build
    alone (as subprocess.run's) leaves swift build and its compilers running
    """
    build:       subprocess.Popen[bytes]
    descendants: list[PID]

    @classmethod
    def from_host(cls, build: subprocess.Popen[bytes]) -> Self:
        return cls(build=build, descendants=descendants_of(build.pid, process_table()))

    def stop(self) -> None:
        """
        SIGTERM all of it, then SIGKILL what is left after the grace
        """
        signal_all([self.build.pid, *self.descendants], signal.SIGTERM)
        deadline = time.monotonic() + STOP_GRACE
        while (alive := self.alive()) and time.monotonic() < deadline:
            time.sleep(POLL)
        signal_all(alive, signal.SIGKILL)
        self.build.wait()

    def alive(self) -> list[PID]:
        return [*([self.build.pid] if self.build.poll() is None else []),
                *(pid for pid in self.descendants if is_running(pid))]


def process_table() -> dict[PID, PID]:
    """
    Each process's parent, from ps; empty where ps can't run (inside the sandbox), so only the build is stopped
    """
    try:
        listing = subprocess.run(PS, capture_output=True, text=True, errors="replace", timeout=PS_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired):
        return {}
    if listing.returncode != 0:
        return {}
    return {int(pid): int(ppid) for line in listing.stdout.splitlines()
            if len(fields := line.split()) == 2 and all(part.isdigit() for part in fields)
            for pid, ppid in [fields]}


def descendants_of(root: PID, parents: dict[PID, PID]) -> list[PID]:
    children: dict[PID, list[PID]] = {}
    for pid, ppid in parents.items():
        children.setdefault(ppid, []).append(pid)
    found:   list[PID] = []
    pending: list[PID] = list(children.get(root, []))
    while pending:
        pid = pending.pop()
        if pid not in found and pid != root:
            found.append(pid)
            pending.extend(children.get(pid, []))
    return found


def signal_all(pids: list[PID], signum: signal.Signals) -> None:
    for pid in pids:
        try:
            os.kill(pid, signum)
        except (ProcessLookupError, PermissionError):
            pass


def is_running(pid: PID) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


@contextmanager
def signals_exit() -> Iterator[None]:
    """
    SIGTERM (a timeout) and SIGINT exit through every finally, so the build stops and the slot is freed
    """
    previous = {each: signal.signal(each, exit_on_signal) for each in SIGNALS}
    try:
        yield
    finally:
        for each, handler in previous.items():
            signal.signal(each, handler)


@contextmanager
def signals_ignored() -> Iterator[None]:
    previous = {each: signal.signal(each, signal.SIG_IGN) for each in SIGNALS}
    try:
        yield
    finally:
        for each, handler in previous.items():
            signal.signal(each, handler)


def exit_on_signal(signum: int, frame: FrameType | None) -> None:
    sys.exit(128 + signum)


def first_line(text: str) -> str:
    return next(iter(text.strip().splitlines()), "")
