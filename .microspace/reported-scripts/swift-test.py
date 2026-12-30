# ---
# description: "by default tests on GitHub (094501): finds or starts the ci.yml run, suite check, for the pushed commit (the inside and the outside suites and a debug build, every test live in the run), waits, and prints the end of a failure's log; refuses uncommitted or unpushed work, naming it; a filter runs only the tests it names on GitHub (ci.yml's filter input, no app build); exit 5 means the run is still going or was cancelled, so run the tool again; the item and priority are not needed then. with local true: run `swift test` for fx-macroscope, on the host with no prompt (every run recorded in the audit trail), in the caller's own checkout (from MICA_CWD: the worktree it is in, or worktrees/<its name>/ when it works from worktrees/, else main; refused when none fits, never main by mistake; or `root`), with the workspace's standard SwiftPM flags (scratch tmp/swift-build, cache tmp/swift-cache, local manifest cache); run inside the sandbox, it adds --skip-update, so the dependencies resolve from the cached clones and Package.resolved, since the sandbox refuses an update. by default the tests that must run outside the sandbox (gated on FX_MACROSCOPE_OUTSIDE_TESTS --- real windows, PTYs, a TCP listener, an interactive zsh, ssh; the suites named Outside...) skip: use that for every targeted test run and the first half of the regression run. this tool never runs them: the outside suite runs only through the unsafe script swift-test-outside, which asks the human to approve every call. returns the exit code, every failing-test and compile-error line, then the tail of the output. before and after the run it looks for orphaned test helpers of this checkout's build (swiftpm-testing-helper, an .xctest, parent pid 1), names them, notes them in tmp/test-orphans.log and stops them. on the host it first claims a build-queue slot (size 1, a test run) for `item` (required, with its `priority`) from the build queue (build-queue, by its installed path) and frees it at the end, on a failure or a stop too (a stop ends swift test and everything it started first); a claim you already hold by hand is used and left held; when the claim waits, it runs nothing and exits 75 (run it again when mail says the slot is free); a failed claim runs nothing and exits 2. inside the sandbox it claims nothing: claim by hand."
# args:
#   - name:        item
#     arg-type:    string
#     description: with local true only (required then, never a default) --- the 6-digit backlog item id the run is for (several joined by commas with no spaces, e.g. 051737,091124), or none (a pin move; ranked high)
#   - name:        local
#     arg-type:    boolean
#     description: true to test on this Mac, in a build-queue slot, as before (default false, which means GitHub)
#   - name:        priority
#     arg-type:    string
#     description: "the item's priority: immediate, top, high, medium, low or none; needed with an item, ignored for none"
#   - name:        filter
#     arg-type:    string
#     description: optional `swift test --filter` pattern (a test or suite name, regex); omit to run every test.
#   - name:        root
#     arg-type:    string
#     description: optional path of the checkout to build and test (main or a folder directly under worktrees/); omit to use the caller's own.
# when: you need to build and run fx-macroscope's Swift tests (targeted, or the regression run)
# timeout: 1700
# stdout: "the build slot's claim, the swift test command, the checkout, whether the outside tests ran, the exit code, the failing lines, a hint when the output inside the sandbox says a pin moved, the tail, then the slot's free"
# ---

"""
Run fx-macroscope's Swift tests on the host, holding a build slot: the outside suite skipped, run only by
swift-test-outside, which sets the approval this script requires; clearing away any test helper a run leaves behind.
"""

from __future__ import annotations

import argparse
import ctypes
import functools
import os
import signal
import subprocess
import sys
import time
from dataclasses     import dataclass, field, replace
from datetime        import datetime
from pathlib         import Path
from typing          import Self

from _checkout   import CheckoutError, CheckoutRule
from _github     import REFUSED_EXIT as GITHUB_REFUSED, GitHubRun
from _build_slot import (SENT_BACK_NOTE, SENT_BACK_CODE, TEST_SIZE, TIMED_OUT_CODE, BuildSlot, ItemID, NO_ITEM, NO_ITEM_RANK,
                         Priority, SentBack, add_slot_arguments, checked_priority, run_build, signals_exit)

type LineCount = int
type PID       = int
type Seconds   = float

WORKSPACE_ROOT:  Path            = Path(__file__).resolve().parents[2]
BUILD_DIR:       str             = "tmp/swift-build"
SWIFTPM_FLAGS:   list[str]       = ["--disable-sandbox",
                                    "--scratch-path",   BUILD_DIR,
                                    "--cache-path",     "tmp/swift-cache",
                                    "--manifest-cache", "local"]
# inside the sandbox an update of the cached clones can never succeed (github.com is refused)
SANDBOX_FLAGS:   list[str]       = ["--skip-update"]
# SwiftPM's errors when a cached clone or Package.resolved lacks a moved pin's revision
PIN_MOVED_ERRORS: tuple[str, ...] = ("unable to read tree",
                                     "an out-of-date resolved file was detected",
                                     "could not be resolved")
PIN_MOVED_HINT:  str             = ("a pin may have moved: follow \"A pin move needs a host `swift package resolve`\" "
                                    "in docs/hard-won-knowledge.md, in this checkout ({root})")
OUTSIDE_TESTS_VAR: str           = "FX_MACROSCOPE_OUTSIDE_TESTS"
# set only by swift-test-outside, the unsafe script the human approves each call of: a reported tool call can't set it
OUTSIDE_VIA_VAR: str             = "FX_SWIFT_TEST_OUTSIDE_VIA"
OUTSIDE_VIA:     str             = "swift-test-outside"
OUTSIDE_REFUSAL: str             = ("error: the outside suite is refused here: it runs real windows, PTYs, listeners and ssh "
                                    "on the human's Mac, so it needs his approval each time; use the unsafe script "
                                    f"{OUTSIDE_VIA}, called with unsandboxed true")
TAIL_LINES:      LineCount       = 150
# ci.yml's suite that runs both test suites and a debug build
GITHUB_SUITE:    str             = "check"
# what ci.yml's run-name puts before a filter, at the end of the title
FILTER_MARK:     str             = " filter: "
FAILURE_MARKERS: set[str]        = {"✘", "error:"}
# a substring, as make-app.py tests it, so a warning glued to other text still counts
WARNING_MARKER:  str             = "warning:"
HELPER_NAME:     str             = "swiftpm-testing-helper"
ORPHAN_LOG:      str             = "tmp/test-orphans.log"
STOP_GRACE:      Seconds         = 2.0
LIBSYSTEM:       str             = "/usr/lib/libSystem.B.dylib"
FILTER_NONE:     int             = 0
# the whole suite runs as these chunks, one `swift test` each, by the first letter of the suite's name: one whole run
# never finished in 1790 s (202904), though every chunk takes about 10 s. Together they match every test id
# ("Module.Suite/test"): `swift test list` gave 5104 ids, every one a capital after the module's dot. A chunk that
# matches no test must never be added: SwiftPM then runs the whole suite, which is the hang itself.
SUITE_CHUNKS:    list[str]       = [r"\.[A-C]", r"\.[D-L]", r"\.[M-R]", r"\.[S-Z]"]
# a chunk past its limit is stopped and named; the first also builds, so its limit is longer (a cold build took 352 s)
FIRST_CHUNK_LIMIT: Seconds       = 900.0
# weighed (202904): QuitAfterWaitTests could take about 400 s if every fake waited its longest, past this limit; that is
# unlikely, and the stop names the chunk. A higher limit would push the sum past the script's own timeout (1700 s, above
# 900 + 3 x 240 = 1620 s)
CHUNK_LIMIT:     Seconds         = 240.0
# each chunk's name, its output as it arrives and its result, flushed, so a stopped run leaves it behind
CHUNK_LOG:       str             = "tmp/swift-test-chunks.log"


def main() -> int:
    argv, local = split_local(sys.argv[1:])
    if not local:
        return github_run(argv)
    try:
        run = SwiftTestRun.from_argv(argv, Path.cwd())
    except CheckoutError as error:
        print(f"error: {error}")
        return 2
    if run.outside and os.environ.get(OUTSIDE_VIA_VAR) != OUTSIDE_VIA:
        print(OUTSIDE_REFUSAL)
        return 2
    if not (run.root / "Package.swift").is_file():
        print(f"error: no Package.swift in {run.root}")
        return 2
    on_host = not is_sandboxed()
    if run.outside and not on_host:
        print("error: the outside suite needs the host, and this run is inside the sandbox")
        return 2
    # a timeout's SIGTERM unwinds through run_build, which stops swift test and everything it started, and the
    # sweep in execute's finally still runs, for any helper left all the same
    if not on_host:
        print("build slot: none claimed inside the sandbox (claim by hand)")
        with signals_exit():
            return run.execute(on_host=False)
    return run.to_slot().around(lambda: run.execute(on_host=True))


def split_local(argv: list[str]) -> tuple[list[str], bool]:
    """
    The arguments without --local, and whether the run is on this Mac: local true, or the outside suite (which never runs on GitHub from here)
    """
    parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
    parser.add_argument("--local", type=boolean_arg, default=False)
    args, rest = parser.parse_known_args(argv)
    return rest, args.local or "--outside" in rest


def github_run(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="run fx-macroscope's swift tests on GitHub", allow_abbrev=False)
    parser.add_argument("--filter",   default=None)
    parser.add_argument("--root",     default=None)
    parser.add_argument("--item",     default=None)
    parser.add_argument("--priority", default=None)
    args = parser.parse_args(argv)
    try:
        root = CheckoutRule.from_environment(WORKSPACE_ROOT, args.root).to_root()
    except CheckoutError as error:
        print(f"error: {error}")
        return GITHUB_REFUSED
    sent_back = SentBack.from_environment()
    return FilteredGitHubRun(root=root, suite=GITHUB_SUITE, filter=args.filter,
                             sent_back=sent_back, item=sent_back.item).execute()


@dataclass(frozen=True)
class FilteredGitHubRun(GitHubRun):
    """
    A GitHub run of only the tests a `swift test --filter` regex names: ci.yml's filter input, and a run titled with that filter
    """

    filter: str | None = None

    def gh(self, *args: str, check: bool = True) -> str:
        extra = ("-f", f"filter={self.filter}") if self.filter and args[:2] == ("workflow", "run") else ()
        return super().gh(*args, *extra, check=check)

    def to_checked(self, args: tuple[str, ...]) -> None:
        super().to_checked(self.without_filter(args))

    def is_wanted(self, run: dict[str, object]) -> bool:
        title  = str(run.get("displayTitle", ""))
        titled = title.endswith(f"{FILTER_MARK}{self.filter}") if self.filter else FILTER_MARK not in title
        return super().is_wanted(run) and titled

    @staticmethod
    def without_filter(args: tuple[str, ...]) -> tuple[str, ...]:
        kept: list[str] = []
        place = 0
        while place < len(args):
            if args[place] == "-f" and args[place + 1:place + 2] and args[place + 1].startswith("filter="):
                place += 2
                continue
            kept.append(args[place])
            place += 1
        return tuple(kept)


def boolean_arg(value: str) -> bool:
    match value:
        case "true":  return True
        case "false": return False
        case _:       raise argparse.ArgumentTypeError(f"expected true or false, got {value!r}")


@dataclass
class SwiftTestRun:
    filter:   str | None
    root:     Path
    outside:  bool     = False
    item:     ItemID   = NO_ITEM
    priority: Priority = NO_ITEM_RANK
    # stamped when the run is made, so a mark older than the run is never about it
    sent_back: SentBack = field(default_factory=SentBack.from_environment)

    @classmethod
    def from_argv(cls, argv: list[str], cwd: Path) -> Self:
        parser = argparse.ArgumentParser(description="run fx-macroscope's swift tests")
        parser.add_argument("--filter",  default=None)
        parser.add_argument("--root",    default=None)
        parser.add_argument("--outside", type=boolean_arg, default=False)
        add_slot_arguments(parser)
        args    = parser.parse_args(argv)
        filter_ = args.filter or None
        if filter_ is not None and filter_.startswith("-"):
            parser.error("--filter must be a test pattern, not another flag")
        # the script lives in the main checkout's .microspace and starts at its root, so the checkout comes from MICA_CWD
        # (173639); cwd stands in only when MICA_CWD is unset (a direct run); a root is refused unless main or under worktrees/
        rule = CheckoutRule.from_environment(WORKSPACE_ROOT, args.root)
        root = (rule if rule.cwd else replace(rule, cwd=cwd.resolve())).to_root()
        return cls(filter=filter_, root=root, outside=args.outside, item=args.item,
                   priority=checked_priority(parser, args))

    def to_label(self) -> str:
        outside = " (outside)" if self.outside else ""
        filter_ = f" --filter {self.filter}" if self.filter else ""
        return f"swift test{outside}{filter_}"

    def to_slot(self) -> BuildSlot:
        return BuildSlot(item=self.item, priority=self.priority, size=TEST_SIZE, run=self.to_label(), sent_back=self.sent_back)

    def to_filters(self) -> list[str | None]:
        # no filter: the whole suite, as chunks; a filter: just that
        return [self.filter] if self.filter else list(SUITE_CHUNKS)

    def to_argv(self, on_host: bool, filter_: str | None = None) -> list[str]:
        filter_ = filter_ or self.filter
        return ["swift", "test", *SWIFTPM_FLAGS, *([] if on_host else SANDBOX_FLAGS),
                *(["--filter", filter_] if filter_ else [])]

    def to_env(self) -> dict[str, str]:
        env = {key: value for key, value in os.environ.items() if key not in (OUTSIDE_TESTS_VAR, OUTSIDE_VIA_VAR)}
        return {**env, OUTSIDE_TESTS_VAR: "1"} if self.outside else env

    def execute(self, on_host: bool) -> int:
        if on_host:
            OrphanSweep.from_host(self.root).report("before this run (left by an earlier one)", self)
        returncode: int | None = None
        try:
            filters = self.to_filters()
            chunked = len(filters) > 1
            log     = self.start_log() if chunked else None
            if log:
                print(f"log of each chunk, as it runs: {log}", flush=True)
            codes: list[tuple[str | None, int]] = []
            for number, filter_ in enumerate(filters, start=1):
                if chunked:
                    print(f"chunk {number}/{len(filters)}: {filter_}", flush=True)
                    write_log(log, f"=== chunk {number}/{len(filters)}: {filter_}\n")
                limit = (FIRST_CHUNK_LIMIT if number == 1 else CHUNK_LIMIT) if chunked else None
                build = functools.partial(run_build, self.to_argv(on_host, filter_), cwd=self.root, tail_lines=TAIL_LINES,
                                          env=self.to_env(), timeout=limit, log=log,
                                          stop_when=self.sent_back)
                proc  = build()
                if self.sent_back.fired and proc.returncode == SENT_BACK_CODE:
                    print(SENT_BACK_NOTE, flush=True)
                    write_log(log, f"=== chunk {number}/{len(filters)}: {filter_}: sent back, stopped\n")
                    returncode = SENT_BACK_CODE
                    return returncode
                if proc.returncode == TIMED_OUT_CODE and chunked:
                    print(f"chunk {number}/{len(filters)} {filter_} TIMED OUT after {limit:.0f} s and was stopped", flush=True)
                self.print_result(proc.returncode, proc.stdout.splitlines(), on_host, filter_)
                write_log(log, f"=== chunk {number}/{len(filters)}: {filter_}: exit {proc.returncode}\n")
                codes.append((filter_, proc.returncode))
            if len(codes) > 1:
                print("chunks:")
                print("\n".join(f"  {chunk}: exit {code}{'  FAILED' if code else ''}{'  (TIMED OUT)' if code == TIMED_OUT_CODE else ''}"
                                for chunk, code in codes))
            returncode = next((code for _, code in codes if code), 0)
            return returncode
        finally:
            if on_host:
                OrphanSweep.from_host(self.root).report(
                    f"after this run (exit code {returncode if returncode is not None else 'none: stopped'})", self)

    def start_log(self) -> Path | None:
        log = self.root / CHUNK_LOG
        try:
            log.parent.mkdir(parents=True, exist_ok=True)
            log.write_text("", encoding="utf-8")
        except OSError:
            return None
        return log

    def print_result(self, returncode: int, lines: list[str], on_host: bool, filter_: str | None = None) -> None:
        # the harness truncates long results from the end, and test summaries come last
        print(f"$ {' '.join(self.to_argv(on_host, filter_))}")
        print(f"checkout: {self.root}")
        print("with the outside tests" if self.outside
              else f"the outside tests skipped ({OUTSIDE_VIA} runs them, with the human's approval)")
        print(f"exit code: {returncode}")
        # a failure deep in a long run must name itself even when the tail scrolls past it
        if failures := [line for line in lines if FAILURE_MARKERS & set(line.split())]:
            print(f"failures ({len(failures)}):")
            print("\n".join(failures))
            print()
        # every warning, once, even from a long build the tail scrolled past (191329); a failure is not repeated here
        if warnings := list(dict.fromkeys(line for line in lines if WARNING_MARKER in line and line not in failures)):
            print(f"warnings ({len(warnings)}):")
            print("\n".join(warnings))
            print()
        # on the host SwiftPM resolves with the network, so these errors there mean a real version problem
        if not on_host and any(error in line for line in lines for error in PIN_MOVED_ERRORS):
            print(PIN_MOVED_HINT.format(root=self.root))
            print()
        if len(lines) > TAIL_LINES:
            print(f"(showing the last {TAIL_LINES} of {len(lines)} lines)")
        print("\n".join(lines[-TAIL_LINES:]))


def write_log(log: Path | None, text: str) -> None:
    if log is None:
        return
    try:
        with log.open("a", encoding="utf-8") as file:
            file.write(text)
    except OSError:
        pass


@dataclass(frozen=True)
class HostProcess:
    pid:     PID
    ppid:    PID
    elapsed: str
    command: str

    @classmethod
    def from_ps_line(cls, line: str) -> Self | None:
        match line.split(None, 3):
            case [pid, ppid, elapsed, command] if pid.isdigit() and ppid.isdigit():
                return cls(pid=int(pid), ppid=int(ppid), elapsed=elapsed, command=command)
            case _:
                return None

    def is_orphaned_helper_of(self, build_dir: Path) -> bool:
        if self.ppid != 1:
            return False
        inside     = f"{build_dir}/"
        # ps gives argv joined by spaces: a checkout path with a space never matches.
        executable = self.command.split(maxsplit=1)[0] if self.command.strip() else ""
        if Path(executable).name == HELPER_NAME:
            return inside in self.command
        return executable.startswith(inside) and ".xctest/" in executable

    def to_line(self) -> str:
        return f"pid {self.pid}, up {self.elapsed}: {self.command}"


@dataclass
class OrphanSweep:
    """
    The orphaned test helpers of one checkout's build: its swift test runs' helpers whose
    parent has gone (reparented to launchd), seen in 20261115111742.
    """
    root:    Path
    orphans: list[HostProcess]

    @classmethod
    def from_host(cls, root: Path) -> Self:
        return cls.from_ps_output(root, list_processes())

    @classmethod
    def from_ps_output(cls, root: Path, output: str) -> Self:
        processes = (HostProcess.from_ps_line(line) for line in output.splitlines())
        build_dir = root / BUILD_DIR
        return cls(root=root, orphans=[p for p in processes if p and p.is_orphaned_helper_of(build_dir)])

    def report(self, when: str, run: SwiftTestRun) -> None:
        if not self.orphans:
            return
        print(f"orphaned test helpers {when}, stopped:")
        print("\n".join(f"  {orphan.to_line()}" for orphan in self.orphans))
        self.to_log(when, run)
        self.stop()

    def to_log(self, when: str, run: SwiftTestRun) -> None:
        stamp = datetime.now().astimezone().isoformat(sep=" ", timespec="seconds")
        entry = [f"{stamp} {when}, filter {run.filter or '(none: the whole suite)'}:",
                 *(f"  {orphan.to_line()}" for orphan in self.orphans)]
        log = self.root / ORPHAN_LOG
        log.parent.mkdir(parents=True, exist_ok=True)
        with log.open("a", encoding="utf-8") as file:
            file.write("\n".join(entry) + "\n")

    def stop(self) -> None:
        for orphan in self.orphans:
            signal_quietly(orphan.pid, signal.SIGTERM)
        deadline = time.monotonic() + STOP_GRACE
        while (alive := [o for o in self.orphans if is_alive(o.pid)]) and time.monotonic() < deadline:
            time.sleep(0.1)
        for orphan in alive:
            signal_quietly(orphan.pid, signal.SIGKILL)


def checkout_of(start: Path) -> Path | None:
    return next((folder for folder in (start, *start.parents) if (folder / "Package.swift").is_file()), None)


def is_sandboxed() -> bool:
    # asks the kernel itself, not a side effect such as a refused pty, which a rule could allow;
    # when it can't be asked, assume the sandbox, so the outside suite never runs by mistake
    try:
        check          = ctypes.CDLL(LIBSYSTEM).sandbox_check
        check.restype  = ctypes.c_int
        check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
    except (OSError, AttributeError):
        return True
    return check(os.getpid(), None, FILTER_NONE) != 0


def list_processes() -> str:
    return subprocess.run(["/bin/ps", "-axww", "-o", "pid=,ppid=,etime=,command="],
                          capture_output=True, text=True, errors="replace").stdout


def signal_quietly(pid: PID, signum: signal.Signals) -> None:
    try:
        os.kill(pid, signum)
    except (ProcessLookupError, PermissionError):
        pass


def is_alive(pid: PID) -> bool:
    try:
        os.kill(pid, 0)
    except (ProcessLookupError, PermissionError):
        return False
    return True


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
