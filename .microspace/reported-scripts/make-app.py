# ---
# description: "RELEASE ON GITHUB (094501): release true, without local true, dispatches ci.yml's suite release on the release tag at HEAD (a v* tag pushed to origin), waits, downloads the signed app, checks that FXMacroscope signed it, and puts it at tmp/FXMacroscope.app; no slot, no item needed; exit 5 means the run is still going, so run the tool again. run RUN downloads a finished run's app the same way (a check run's debug app goes to tmp/FXMacroscope-dev.app). neither replaces a bundle that is running. every other build (debug, preview, release with local true) is this, on this Mac: build fx-macroscope's app bundle with scripts/make-app, on the host, OUTSIDE the sandbox --- the sandbox blocks make-app's pgrep guard and Xcode's actool, which compiles the app icon. runs exactly scripts/make-app, debug or release, in the caller's own checkout (from MICA_CWD: the worktree it is in, or worktrees/<its name>/ when it works from worktrees/, else main; refused when none fits, never main by mistake); the first output line names the checkout; no other command except the preview below. release builds tmp/FXMacroscope.app in that checkout (the installed bundle ID; the install-app script installs only main's tmp/FXMacroscope.app); debug builds tmp/FXMacroscope-dev.app (its own bundle ID, au.fjcp.fx-macroscope.dev, runnable only as the CPU fixture or a preview, never installed). it refuses (as make-app does) while the bundle it would replace is running. it first claims a build-queue slot (size 2, a build) for `item` (required, with its `priority`) from the build queue (build-queue, by its installed path) and frees it at the end, on a failure or a stop too (a stop ends the build and everything it started first); a claim you already hold by hand is used and left held; when the claim waits, it builds nothing and exits 75 (run it again when mail says the slot is free); a failed claim builds nothing and exits 2. PREVIEW (122002, a big UI rework's first piece): `preview` SCREEN quits a running preview, builds the debug bundle (in `worktree`, a folder name under worktrees/, else the caller's own checkout), frees the slot, then opens the bundle with -PreviewScreen SCREEN, left open on the human's Mac under macOS's launchd until closed or replaced (one preview at a time); it refuses while a CPU fixture run is going. `preview-stop` true quits the running preview and builds nothing. It never touches the human's own FXMacroscope (another bundle ID, found by the debug bundle's path)."
# args:
#   - name:        item
#     description: needed for a build on this Mac, never a default --- the 6-digit backlog item id the build is for (several joined by commas with no spaces, e.g. 051737,091124), or none (a pin move; ranked high)
#   - name:        local
#     description: with release, true to build the release on this Mac in a build-queue slot (default false, which means GitHub)
#     arg-type:    boolean
#   - name:        run
#     description: the id of a finished ci.yml run, in digits, to download its app instead of building
#   - name:        priority
#     description: "the item's priority: immediate, top, high, medium, low or none; needed with an item, ignored for none"
#   - name:        release
#     description: build the release configuration (default false, a debug build)
#     arg-type:    boolean
#   - name:        preview
#     description: "a preview screen's name (lower-case letters, digits and hyphens): build the debug bundle, then open it on that screen and leave it open; never with release"
#   - name:        worktree
#     description: "with preview: the folder name under worktrees/ to build in (default the caller's own checkout)"
#   - name:        preview-stop
#     description: quit the running preview and build nothing (true)
#     arg-type:    boolean
# timeout: 1200
# stdout: "the build slot's claim, make-app's exit code, every warning: and error: line, the tail of its output, then the slot's free; a preview then says it opened (or why it refused)"
# ---

"""
Run scripts/make-app on the host, holding a build slot, reporting warnings and the tail of the build; or open and stop a preview.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from collections.abc import Callable
from dataclasses     import dataclass
from pathlib         import Path
from typing          import Any, Self

from _build_slot import BUILD_SIZE, BuildSlot, ItemID, Priority, add_slot_arguments, checked_priority, run_build
from _checkout   import CheckoutError, CheckoutRule
from _github     import FAILED_EXIT, REFUSED_EXIT, RUN_FIELDS, WAITING_EXIT, GitHubRun, RunRefused

type PID        = int
type Seconds    = float
type ScreenName = str

WORKSPACE_ROOT: Path            = Path(__file__).resolve().parents[2]
TAIL_LINES:     int             = 40
SCREEN:         re.Pattern[str] = re.compile(r"[a-z0-9][a-z0-9-]*")
FOLDER:         re.Pattern[str] = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
DEV_BINARY:     str             = "FXMacroscope-dev.app/Contents/MacOS/fx-macroscope"
PREVIEW_FLAG:   str             = "-PreviewScreen"
FIXTURE_FLAG:   str             = "-CPUFixtureRows"
DEV_BUNDLE:     str             = "tmp/FXMacroscope-dev.app"
RELEASE_BUNDLE: str             = "tmp/FXMacroscope.app"
RUN_ID:         re.Pattern[str] = re.compile(r"[0-9]+")
SIGNER:         str             = "Authority=FXMacroscope"
CODESIGN:       str             = "/usr/bin/codesign"
DITTO:          str             = "/usr/bin/ditto"
PS:             list[str]       = ["/bin/ps", "-axo", "pid=,command="]
OPEN:           str             = "/usr/bin/open"
QUIT_WAIT:      Seconds         = 5.0
POLL:           Seconds         = 0.1


def main() -> int:
    try:
        github = GitHubApp.from_argv(sys.argv[1:], WORKSPACE_ROOT)
    except CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    if github is not None:
        return github.execute()
    build = Build.from_argv(sys.argv[1:])
    try:
        root = build.to_root(WORKSPACE_ROOT)
    except CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    if root is None:
        print(f"ERROR: no scripts/make-app in {build.to_checkout(WORKSPACE_ROOT)}", file=sys.stderr)
        return 2
    print(f"checkout: {root}")
    if build.preview_stop:
        return Previews.from_host().report_stop()
    if build.preview is None:
        return build.to_slot().around(lambda: build.execute(root))
    return build.run_preview(root)


def host_tool(argv: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(argv, capture_output=True, text=True, errors="replace")


def boolean_arg(value: str) -> bool:
    match value:
        case "true":  return True
        case "false": return False
        case _:       raise argparse.ArgumentTypeError(f"expected true or false, got {value!r}")


def pattern_arg(pattern: re.Pattern[str], what: str) -> Callable[[str], str]:
    def check(value: str) -> str:
        if not pattern.fullmatch(value):
            raise argparse.ArgumentTypeError(f"expected {what}, got {value!r}")
        return value
    return check


def alive(pid: PID) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


@dataclass
class Previews:
    """
    The debug bundle's running processes, found by the bundle's path: never the human's own app
    """
    previews: list[PID]
    fixtures: list[PID]

    @classmethod
    def from_host(cls) -> Self:
        listing  = subprocess.run(PS, capture_output=True, text=True, errors="replace").stdout
        previews: list[PID] = []
        fixtures: list[PID] = []
        for line in listing.splitlines():
            pid, _, command = line.strip().partition(" ")
            if DEV_BINARY not in command or not pid.isdigit():
                continue
            if PREVIEW_FLAG in command:
                previews.append(int(pid))
            elif FIXTURE_FLAG in command:
                fixtures.append(int(pid))
        return cls(previews, fixtures)

    def stop(self) -> list[PID]:
        """
        Quit the previews; return those still running after QUIT_WAIT
        """
        for pid in self.previews:
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        deadline = time.monotonic() + QUIT_WAIT
        while any(alive(pid) for pid in self.previews) and time.monotonic() < deadline:
            time.sleep(POLL)
        return [pid for pid in self.previews if alive(pid)]

    def report_stop(self) -> int:
        if survivors := self.stop():
            print(f"ERROR: preview-stop: still running after {QUIT_WAIT:g} s: {', '.join(map(str, survivors))}", file=sys.stderr)
            return 1
        print(f"preview-stop: quit {len(self.previews)} preview(s)" if self.previews else "preview-stop: no preview was open")
        return 0


@dataclass
class GitHubApp:
    """
    The app from a GitHub run: a release on its tag, or a finished run's by id; checked, then put where make-app puts its own
    """
    root:   Path
    run_id: str | None = None
    tool:   Callable[[list[str]], subprocess.CompletedProcess[str]] = host_tool
    github: Callable[..., GitHubRun] = GitHubRun

    @classmethod
    def from_argv(cls, argv: list[str], workspace: Path, **fields: Any) -> Self | None:
        """
        None when the arguments ask for a build on this Mac
        """
        parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
        parser.add_argument("--release", type=boolean_arg, default=False)
        parser.add_argument("--local",   type=boolean_arg, default=False)
        parser.add_argument("--run",     type=pattern_arg(RUN_ID, "a run id: digits"), default=None)
        parser.add_argument("--preview", default=None)
        parser.add_argument("--preview-stop", type=boolean_arg, default=False)
        args, _ = parser.parse_known_args(argv)
        release = args.release and not args.local and args.preview is None and not args.preview_stop
        if args.run is None and not release:
            return None
        return cls(root=CheckoutRule.from_environment(workspace).to_root(), run_id=args.run, **fields)

    def execute(self) -> int:
        try:
            print(f"checkout: {self.root}")
            run = self.to_finished_run()
            if run["status"] != "completed":
                print(f"still running: {run['url']}\nrun the same tool again to keep waiting for it")
                return WAITING_EXIT
            print(f"run {run['conclusion']}: {run['url']}")
            if run["conclusion"] != "success":
                print(self.to_github(None).to_failure_log(run))
                return FAILED_EXIT
            return self.to_installed(run)
        except RunRefused as refusal:
            print(f"refused: {refusal}")
            return REFUSED_EXIT

    def to_github(self, tag: str | None) -> GitHubRun:
        return self.github(root=self.root, suite="release" if tag else None, tag=tag)

    def to_finished_run(self) -> dict[str, object]:
        if self.run_id:
            return json.loads(self.to_github(None).gh("run", "view", self.run_id, "--json", RUN_FIELDS))
        tag    = self.to_release_tag()
        github = self.to_github(tag)
        commit, ref = github.to_pushed_commit()
        print(f"commit: {commit} on {tag}")
        run = github.to_run(commit, ref)
        print(f"run: {run['url']}")
        return github.wait_for(run)

    def to_release_tag(self) -> str:
        tags = self.to_github(None).git("tag", "--points-at", "HEAD").split()
        if not (releases := [tag for tag in tags if tag.startswith("v")]):
            raise RunRefused("no release tag (v...) at HEAD: tag the release commit and push it first")
        return releases[0]

    def to_installed(self, run: dict[str, object]) -> int:
        release = "[release]" in str(run.get("displayTitle", ""))
        target  = self.root / (RELEASE_BUNDLE if release else DEV_BUNDLE)
        if self.is_running(target):
            raise RunRefused(f"{target} is running: quit it first")
        folder = self.root / "tmp" / f"github-run-{run['databaseId']}"
        shutil.rmtree(folder, ignore_errors=True)
        self.to_github(None).download(run, folder / "download", "FXMacroscope" if release else "FXMacroscope-dev")
        if not (zips := sorted((folder / "download").rglob("*.zip"))):
            raise RunRefused(f"the run has no app zip: {run['url']}")
        self.must_succeed([DITTO, "-x", "-k", str(zips[0]), str(folder / "app")], "unzipping the app")
        if not (apps := sorted((folder / "app").glob("*.app"))):
            raise RunRefused("the zip holds no .app")
        self.must_succeed([CODESIGN, "--verify", "--deep", "--strict", str(apps[0])], "the signature check")
        signer = self.tool([CODESIGN, "-dvv", str(apps[0])])
        if release and SIGNER not in (signer.stderr + signer.stdout).splitlines():
            raise RunRefused(f"a release app must be signed by FXMacroscope, and {apps[0].name} is not")
        shutil.rmtree(target, ignore_errors=True)
        shutil.move(str(apps[0]), str(target))
        shutil.rmtree(folder, ignore_errors=True)
        print(f"app: {target} ({'signed by FXMacroscope' if release else 'debug, any signature'})")
        return 0

    def is_running(self, target: Path) -> bool:
        return f"{target}/Contents/MacOS/" in self.tool(PS).stdout

    def must_succeed(self, argv: list[str], what: str) -> None:
        if (done := self.tool(argv)).returncode != 0:
            raise RunRefused(f"{what} failed ({done.returncode}): {(done.stderr or done.stdout).strip()}")


@dataclass
class Build:
    release:      bool
    item:         ItemID
    priority:     Priority
    preview:      ScreenName | None = None
    worktree:     str | None        = None
    preview_stop: bool              = False

    @classmethod
    def from_argv(cls, argv: list[str]) -> Self:
        parser = argparse.ArgumentParser(description="run scripts/make-app on the host")
        parser.add_argument("--release", type=boolean_arg, default=False)
        parser.add_argument("--preview", type=pattern_arg(SCREEN, "a screen name: lower-case letters, digits, hyphens"))
        parser.add_argument("--worktree", type=pattern_arg(FOLDER, "a folder name under worktrees/"))
        parser.add_argument("--preview-stop", type=boolean_arg, default=False)
        # GitHubApp.from_argv has already taken the GitHub forms; here --local only says the release is on this Mac
        parser.add_argument("--local", type=boolean_arg, default=False)
        add_slot_arguments(parser)
        args = parser.parse_args(argv)
        if args.preview_stop and args.release:
            parser.error("--preview-stop builds nothing, so --release has no meaning with it")
        if args.preview and (args.release or args.preview_stop):
            parser.error("--preview is a debug build, and not with --preview-stop")
        if args.worktree and not args.preview:
            parser.error("--worktree is for --preview")
        return cls(release=args.release, item=args.item, priority=checked_priority(parser, args),
                   preview=args.preview, worktree=args.worktree, preview_stop=args.preview_stop)

    def to_slot(self) -> BuildSlot:
        return BuildSlot(item=self.item, priority=self.priority, size=BUILD_SIZE, run="make-app " + ("release" if self.release else "debug"))

    def to_root(self, workspace: Path) -> Path | None:
        root = self.to_checkout(workspace)
        return root if (root / "scripts/make-app").is_file() else None

    def to_checkout(self, workspace: Path) -> Path:
        # without --worktree, the caller's own checkout from MICA_CWD, never main by mistake (173639)
        return workspace / "worktrees" / self.worktree if self.worktree else CheckoutRule.from_environment(workspace).to_root()

    @property
    def argv(self) -> list[str]:
        return ["/bin/zsh", "scripts/make-app", "release" if self.release else "debug"]

    def execute(self, root: Path) -> int:
        result = run_build(self.argv, cwd=root, tail_lines=TAIL_LINES)
        print(self.report(result.returncode, result.stdout.splitlines()))
        return result.returncode

    def run_preview(self, root: Path) -> int:
        previews = Previews.from_host()
        if previews.fixtures:
            print("ERROR: a CPU fixture run is going and is being measured: no preview now", file=sys.stderr)
            return 1
        if survivors := previews.stop():
            print(f"ERROR: a preview would not quit (pid {', '.join(map(str, survivors))}): nothing built", file=sys.stderr)
            return 1
        if (code := self.to_slot().around(lambda: self.execute(root))) != 0:
            return code
        opened = subprocess.run([OPEN, "-n", str(root / DEV_BUNDLE), "--args", PREVIEW_FLAG, str(self.preview)])
        print(f"preview {self.preview}: opened" if opened.returncode == 0 else f"preview {self.preview}: open failed ({opened.returncode})")
        return opened.returncode

    def report(self, code: int, lines: list[str]) -> str:
        findings = [line for line in lines if "warning:" in line or "error:" in line]
        return "\n".join([f"make-app {self.argv[-1]}: exit code {code}",
                          f"warning/error lines: {len(findings)}", *findings,
                          "--- tail ---", *lines[-TAIL_LINES:]])


if __name__ == "__main__":
    sys.exit(main())
