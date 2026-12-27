#!/usr/bin/env -S uv run --script
# ---
# description: install fx-macroscope's freshly built bundle (tmp/FXMacroscope.app) into ~/Applications, on the host, OUTSIDE the sandbox --- the sandbox cannot write there. installs OVER the running app (the normal case --- the running process stays on the old version until the human relaunches it; never quit the app first). refuses only when the source bundle is missing or badly signed. building stays in the sandbox (scripts/make-app); this does the host-only step. prints the installed version.
# args:
#   - name: app
#     arg-type: string
#     description: the bundle to install, relative to the workspace root (default tmp/FXMacroscope.app).
#   - name: dest
#     arg-type: string
#     description: where to install it (default ~/Applications/FXMacroscope.app).
# timeout: 300
# ---

"""
Install fx-macroscope's built bundle into ~/Applications, guarded.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib   import Path
from typing    import Self

WORKSPACE_ROOT: Path = Path(__file__).resolve().parents[2]
BINARY_TAIL:    str  = "FXMacroscope.app/Contents/MacOS/fx-macroscope"


def main() -> int:
    install = Install.from_argv(sys.argv[1:])
    if not (WORKSPACE_ROOT / "Package.swift").is_file():
        print(f"error: no Package.swift in {WORKSPACE_ROOT}")
        return 2
    return install.execute()


def run(argv: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(argv, cwd=WORKSPACE_ROOT, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, errors="replace")


@dataclass
class Install:
    app: Path
    dest: Path

    @classmethod
    def from_argv(cls, argv: list[str]) -> Self:
        parser = argparse.ArgumentParser(description="install the built fx-macroscope app")
        parser.add_argument("--app", default="tmp/FXMacroscope.app")
        parser.add_argument("--dest", default="~/Applications/FXMacroscope.app")
        args = parser.parse_args(argv)
        app = Path(args.app)
        app = app if app.is_absolute() else WORKSPACE_ROOT / app
        dest = Path(args.dest).expanduser()
        return cls(app=app, dest=dest)

    def app_is_running(self) -> bool:
        # ps -axo comm= gives full executable paths; pgrep -f missed the app on 12 Oct.
        listing = run(["ps", "-axo", "comm="]).stdout
        return any(line.rstrip().endswith(BINARY_TAIL) for line in listing.splitlines())

    def check_signature(self, bundle: Path) -> bool:
        verify = run(["codesign", "--verify", "--strict", str(bundle)])
        return verify.returncode == 0

    def installed_version(self) -> str:
        plist = run(["/usr/libexec/PlistBuddy", "-c", "Print :CFBundleShortVersionString",
                     "-c", "Print :CFBundleVersion", str(self.dest / "Contents/Info.plist")])
        parts = plist.stdout.split()
        return f"{parts[0]} (build {parts[1]})" if len(parts) == 2 else plist.stdout.strip()

    def execute(self) -> int:
        # Installing OVER the running app is the normal case (the human's call, 14 Oct): the
        # running process keeps its own mappings and stays on the old version until he
        # relaunches it. Quitting or killing it stays forbidden --- a MICA session lives
        # inside --- so this never launches or relaunches over a live instance.
        was_running = self.app_is_running()
        if was_running:
            print("note: FXMacroscope is running; it keeps the old version until relaunch")
        if not (self.app / "Contents/Info.plist").is_file():
            print(f"error: {self.app} is not an app bundle --- run scripts/make-app release first")
            return 2
        if not self.check_signature(self.app):
            print(f"error: {self.app} fails codesign --verify --strict; rebuild it")
            return 2
        # Remove-then-copy, never ditto over the old bundle: a merge can leave files the
        # new build no longer has, and the signature then covers stale contents.
        if self.dest.exists():
            removed = run(["rm", "-rf", str(self.dest)])
            if removed.returncode != 0:
                print(removed.stdout)
                return removed.returncode
        copy = run(["ditto", str(self.app), str(self.dest)])
        if copy.returncode != 0:
            print(copy.stdout)
            return copy.returncode
        if not self.check_signature(self.dest):
            print(f"error: the installed copy at {self.dest} failed verification --- "
                  "restoring is manual (the source bundle is untouched)")
            return 2
        version = self.installed_version()
        print(f"installed {version} at {self.dest}")
        if was_running:
            print("relaunch the app to pick it up (quitting it is yours to do)")
            return 0
        run(["open", "-a", str(self.dest)])
        for _ in range(20):
            time.sleep(0.5)
            if self.app_is_running():
                print("the app is running")
                return 0
        print("warning: the app did not report as running within 10 s (check the GUI)")
        return 1


if __name__ == "__main__":
    sys.exit(main())
