#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# ///
"""Keep the build tool from rebuilding unchanged files after a fresh checkout (111103).

A checkout dates every file now, so a restored build folder looks out of date.
- `--save LIST`: record path, SHA-256 and modification time (ns) of each git-tracked file in LIST.
- `--restore LIST`: for each file whose hash still matches, set the saved time; others keep theirs.
- A missing or damaged LIST changes nothing and exits 0: the build is then a plain full build.
Run from the repo root (or pass `--root`).
"""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path


def tracked(root: Path) -> list[str]:
    out = subprocess.run(["git", "-C", str(root), "ls-files", "-z"], check=True, capture_output=True).stdout
    return [p for p in out.decode().split("\0") if p]


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def save(root: Path, list_path: Path) -> int:
    entries = {}
    for rel in tracked(root):
        p = root / rel
        if p.is_symlink() or not p.is_file():
            continue
        entries[rel] = {"sha256": digest(p), "mtime_ns": p.stat().st_mtime_ns}
    list_path.parent.mkdir(parents=True, exist_ok=True)
    list_path.write_text(json.dumps(entries))
    print(f"saved {len(entries)} file times to {list_path}")
    return 0


def restore(root: Path, list_path: Path) -> int:
    try:
        entries = json.loads(list_path.read_text())
        if not isinstance(entries, dict):
            raise ValueError("not an object")
    except (OSError, ValueError) as e:
        print(f"no usable time list ({e}); nothing restored")
        return 0
    restored = changed = 0
    for rel in tracked(root):
        p = root / rel
        saved = entries.get(rel)
        if p.is_symlink() or not p.is_file() or not isinstance(saved, dict):
            continue
        try:
            same = digest(p) == saved["sha256"]
            if same:
                st = p.stat()
                os.utime(p, ns=(st.st_atime_ns, int(saved["mtime_ns"])))
        except (KeyError, TypeError, ValueError, OSError):
            continue
        if same:
            restored += 1
        else:
            changed += 1
    print(f"restored {restored} file times; {changed} changed files keep their checkout time")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--save", metavar="LIST")
    mode.add_argument("--restore", metavar="LIST")
    ap.add_argument("--root", default=".")
    a = ap.parse_args()
    root = Path(a.root).resolve()
    if a.save:
        return save(root, Path(a.save))
    return restore(root, Path(a.restore))


if __name__ == "__main__":
    sys.exit(main())
