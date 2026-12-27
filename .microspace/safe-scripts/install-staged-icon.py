# ---
# description: "move a staged app icon into place, on the host, OUTSIDE the sandbox (which cannot write Support/). takes no arguments: it moves the fixed staging package docs/images/AppIcon.icon/ over Support/icon/AppIcon.icon/, after checking the staged package is a real directory with no symlinks anywhere and a valid icon.json. the package it replaces is kept in tmp/AppIcon.icon.replaced/ (git has it too). use it after generating a new Icon Composer package in docs/images/; then build with the make-app script."
# args: []
# timeout: 60
# stdout: what it moved, then git status for the two paths
# ---

"""
Move the staged Icon Composer package into Support/icon/, guarded.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib     import Path
from typing      import Self

WORKSPACE_ROOT: Path = Path(__file__).resolve().parents[2]
STAGED:         str  = "docs/images/AppIcon.icon"
TARGET:         str  = "Support/icon/AppIcon.icon"
REPLACED:       str  = "tmp/AppIcon.icon.replaced"


class Refusal(Exception): ...


def main() -> int:
    if len(sys.argv) > 1:
        print("ERROR: install-staged-icon takes no arguments", file=sys.stderr)
        return 2
    try:
        move = IconMove.from_root(WORKSPACE_ROOT)
        move.check()
        move.execute()
    except Refusal as refusal:
        print(f"ERROR: {refusal}", file=sys.stderr)
        return 1
    print(move.status())
    return 0


@dataclass
class IconMove:
    root:     Path
    staged:   Path
    target:   Path
    replaced: Path

    @classmethod
    def from_root(cls, root: Path) -> Self:
        if not (root / "Package.swift").is_file():
            raise Refusal(f"no Package.swift in {root}")
        return cls(root=root, staged=root / STAGED, target=root / TARGET, replaced=root / REPLACED)

    def check(self) -> None:
        if self.staged.is_symlink() or not self.staged.is_dir():
            raise Refusal(f"nothing staged: {STAGED}/ is not a directory")
        if links := [path for path in self.staged.rglob("*") if path.is_symlink()]:
            raise Refusal(f"the staged package holds a symlink: {links[0].relative_to(self.root)}")
        manifest = self.staged / "icon.json"
        if not manifest.is_file():
            raise Refusal(f"{STAGED}/icon.json is missing")
        try:
            document = json.loads(manifest.read_text(encoding="utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as error:
            raise Refusal(f"{STAGED}/icon.json is not valid JSON: {error}") from error
        if not isinstance(document, dict):
            raise Refusal(f"{STAGED}/icon.json is not a JSON object")
        if not self.target.parent.is_dir() or self.target.parent.is_symlink():
            raise Refusal(f"{self.target.parent.relative_to(self.root)}/ is not a directory")

    def execute(self) -> None:
        had_target = self.target.exists()
        if had_target:
            if self.replaced.exists():
                shutil.rmtree(self.replaced)
            self.replaced.parent.mkdir(exist_ok=True)
            self.target.rename(self.replaced)
        try:
            self.staged.rename(self.target)
        except OSError as error:
            if had_target:
                self.replaced.rename(self.target)
            raise Refusal(f"the move failed, {TARGET} is as it was: {error}") from error
        kept = f"; the old package is in {REPLACED}/" if had_target else ""
        print(f"moved {STAGED}/ to {TARGET}/{kept}")

    def status(self) -> str:
        result = subprocess.run(["git", "status", "--short", "--", STAGED, TARGET],
                                cwd=self.root, capture_output=True, text=True, errors="replace")
        return result.stdout.rstrip() or "git status: no changes (the staged package matched the old one)"


if __name__ == "__main__":
    sys.exit(main())
