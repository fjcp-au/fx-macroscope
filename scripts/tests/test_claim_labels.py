"""
Tests for the command label the heavy build scripts pass to their claim (044546): `swift-test` and `make-app`.
"""

from __future__ import annotations

import importlib.util
import os
import sys
from pathlib import Path
from types   import ModuleType

import pytest

MICROSPACE: Path = Path(__file__).resolve().parents[2] / ".microspace"
REPORTED:   Path = Path(os.environ.get("REPORTED_SCRIPTS_DIR", MICROSPACE / "reported-scripts"))

if str(REPORTED) not in sys.path:
    sys.path.append(str(REPORTED))


def load(name: str, file: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name, REPORTED / file)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


swift_test = load("swift_test_labels", "swift-test.py")
make_app   = load("make_app_labels", "make-app.py")


class TestSwiftTestLabel:
    @pytest.mark.parametrize(("outside", "filter_", "label"), [
        (False, None,      "swift test"),
        (True,  None,      "swift test (outside)"),
        (False, "Foo",     "swift test --filter Foo"),
        (True,  "Foo|Bar", "swift test (outside) --filter Foo|Bar"),
    ])
    def test_the_claim_carries_the_command(self, outside: bool, filter_: str | None, label: str) -> None:
        run = swift_test.SwiftTestRun(filter=filter_, root=Path("."), outside=outside)
        assert run.to_slot().run == label
        assert run.to_slot().size == 1


class TestMakeAppLabel:
    @pytest.mark.parametrize(("release", "label"), [(True, "make-app release"), (False, "make-app debug")])
    def test_the_claim_carries_the_command(self, release: bool, label: str) -> None:
        build = make_app.Build(release=release, item="none", priority="high")
        assert build.to_slot().run == label
        assert build.to_slot().size == 2
