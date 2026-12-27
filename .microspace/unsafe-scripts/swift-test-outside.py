# ---
# description: "run fx-macroscope's Swift tests with the outside suite too (real windows, PTYs, a TCP listener, an interactive zsh, ssh; the suites named Outside...), the one way to run it. an unsafe script, so it runs only when called with unsandboxed true, with the human's approval each time (the prompt shows the item, priority and filter); never call it without that, and use it only at the regression run or for an outside suite arch names. it hands everything to swift-test's own run (the build slot for `item`, the orphan sweep, the failing lines and the tail), with the outside suite switched on; a call inside the sandbox refuses and runs nothing."
# args:
#   - name:        item
#     arg-type:    string
#     description: required, never a default --- the 6-digit backlog item id the run is for (several joined by commas with no spaces, e.g. 051737,091124), or none (a pin move; ranked high)
#     required:    true
#   - name:        priority
#     arg-type:    string
#     description: "the item's priority: immediate, top, high, medium, low or none; needed with an item, ignored for none"
#   - name:        filter
#     arg-type:    string
#     description: optional `swift test --filter` pattern (a test or suite name, regex); omit to run every test.
#   - name:        root
#     arg-type:    string
#     description: optional path of the checkout to build and test (e.g. a git worktree under worktrees/); omit to use the one the working directory is in.
# timeout: 1200
# stdout: "swift-test's result: the build slot's claim, the swift test command, the checkout, that the outside tests ran, the exit code, the failing lines, the tail, then the slot's free; exit 2 on a refusal"
# ---

"""
Run fx-macroscope's Swift tests with the outside suite, behind the human's approval of each call: the approval is
set for swift-test's own run, which refuses the outside suite without it.
"""

from __future__ import annotations

import importlib.util
import os
import sys
from pathlib import Path
from types   import ModuleType

REPORTED_SCRIPTS: Path = Path(__file__).resolve().parents[1] / "reported-scripts"
OUTSIDE_VIA_VAR:  str  = "FX_SWIFT_TEST_OUTSIDE_VIA"
OUTSIDE_VIA:      str  = "swift-test-outside"


def main() -> int:
    run = swift_test_script()
    if run.is_sandboxed():
        print("error: swift-test-outside needs the host: call it with unsandboxed true, so the human is asked")
        return 2
    # the one argument parser is swift-test's; the outside switch is set here, and a caller's own is refused
    if "--outside" in sys.argv:
        print("error: --outside is not an argument of swift-test-outside: it always runs the outside suite")
        return 2
    sys.argv = [*sys.argv, "--outside", "true"]
    os.environ[OUTSIDE_VIA_VAR] = OUTSIDE_VIA
    try:
        return run.main()
    finally:
        os.environ.pop(OUTSIDE_VIA_VAR, None)


def swift_test_script() -> ModuleType:
    # beside the reported script, whose own imports (_build_slot) need its folder on the path
    if str(REPORTED_SCRIPTS) not in sys.path:
        sys.path.append(str(REPORTED_SCRIPTS))
    spec = importlib.util.spec_from_file_location("swift_test", REPORTED_SCRIPTS / "swift-test.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
