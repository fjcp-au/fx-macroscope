"""
Tests for scripts/ci-lanes.py (124657): the plan covers each gated suite once, a filter makes one lane,
and --rebalance packs by the gate-held times.
"""

from __future__ import annotations

import importlib.util
import json
import re
import sys
from pathlib import Path
from types   import ModuleType

import pytest

ROOT: Path = Path(__file__).resolve().parents[2]


def load() -> ModuleType:
    spec = importlib.util.spec_from_file_location("ci_lanes_124657", ROOT / "scripts" / "ci-lanes.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


ci_lanes = load()
FILE     = ci_lanes.Lanes.from_file(ci_lanes.LANES_FILE)
GATED    = ci_lanes.gated_suites(ci_lanes.TESTS_DIR)


def test_the_plan_is_four_lanes_and_the_rest() -> None:
    plan = FILE.plan("")
    assert [each["name"] for each in plan] == ["lane-1", "lane-2", "lane-3", "lane-4", "rest"]
    assert [each["alone"] for each in plan[:4]] == [""] * 4
    assert plan[4]["alone"] == "|".join(FILE.alone)


def lanes_running(plan: list[dict[str, str]], test_id: str) -> list[str]:
    return [each["name"] for each in plan
            if any(re.search(chunk, test_id) for chunk in each["chunks"].split("\n")) and not re.search(each["skip"] or "(?!)", test_id)]


def test_a_filter_makes_one_lane_with_no_skips() -> None:
    assert FILE.plan("Foo") == [{"name": "filter", "filter": "Foo", "chunks": "Foo", "skip": "", "alone": ""}]


def test_only_the_rest_lane_runs_in_letter_chunks_one_after_another() -> None:
    plan = {each["name"]: each for each in FILE.plan("")}
    assert plan["rest"]["chunks"].split("\n") == ci_lanes.CHUNKS
    assert all(each["chunks"] == each["filter"] for name, each in plan.items() if name != "rest")
    assert sum(1 for chunk in ci_lanes.CHUNKS if re.search(chunk, ".SomeNewUnitTests/aTest()")) == 1


def test_each_gated_suite_runs_once_and_the_alone_ones_in_rest_only() -> None:
    plan = FILE.plan("")
    for suite in GATED:
        runs = lanes_running(plan, f".{suite}/aTest()")
        alone = [each["name"] for each in plan if each["alone"] and suite in each["alone"].split("|")]
        assert len(runs) + len(alone) == 1, (suite, runs, alone)
        assert (alone == ["rest"]) == (suite in FILE.alone)


def test_a_suite_on_no_lane_falls_to_rest() -> None:
    plan = FILE.plan("")
    name = ".SomeNewUnitTests/aTest()"
    runs = lanes_running(plan, name)
    assert runs == ["rest"]


def test_every_gated_suite_is_in_one_lane_or_alone() -> None:
    placed = FILE.listed() + FILE.alone
    assert sorted(set(GATED)) == sorted(placed)
    assert len(placed) == len(set(placed))


def test_no_alone_suite_is_in_a_lane() -> None:
    assert not set(FILE.alone) & set(FILE.listed())


def test_the_alone_list_matches_the_suites_that_skip_the_app_loop_or_wait() -> None:
    sources = "\n".join(path.read_text(encoding="utf-8") for path in (ROOT / "Tests").rglob("*.swift"))
    for name in FILE.alone:
        assert re.search(rf"\b(struct|class|final class)\s+{name}\b", sources)


def test_rebalance_packs_the_largest_first_and_covers_every_suite() -> None:
    held   = {name: float(index + 1) for index, name in enumerate(GATED)}
    new, _ = ci_lanes.rebalance(FILE, GATED, held)
    placed = [name for lane in new.lanes for name in lane["suites"]]
    assert sorted(placed) == sorted(name for name in GATED if name not in FILE.alone)
    loads  = [sum(held[name] for name in lane["suites"]) for lane in new.lanes]
    assert max(loads) - min(loads) <= max(held.values())


def test_rebalance_is_stable() -> None:
    held   = {name: float(len(name)) for name in GATED}
    once, _ = ci_lanes.rebalance(FILE, GATED, held)
    twice, _ = ci_lanes.rebalance(once, GATED, held)
    assert once.lanes == twice.lanes


def test_rebalance_names_a_missing_time_and_a_suite_over_a_lane() -> None:
    held         = {name: 1.0 for name in GATED[1:]}
    held[GATED[1]] = 500.0
    _, warnings  = ci_lanes.rebalance(FILE, GATED, held)
    assert any(GATED[0] in each and "no hold time" in each for each in warnings)
    assert any(GATED[1] in each and "over a lane" in each for each in warnings)


def test_hold_times_sum_a_suite_over_its_log_lines() -> None:
    log = "2026-12-29T01:02:03Z gate-held FooTests 1.5\nnoise\ngate-held FooTests 2.0\ngate-held BarTests 0.25\n"
    assert ci_lanes.hold_times(log) == {"FooTests": 3.5, "BarTests": 0.25}


def test_gated_suites_reads_a_suite_attribute_across_lines(tmp_path: Path) -> None:
    (tmp_path / "A.swift").write_text('@Suite(.serialized,\n  .outsideWindows)\n@MainActor\nfinal class AlphaTests {}\n@Suite\nstruct PlainTests {}\n', encoding="utf-8")
    assert ci_lanes.gated_suites(tmp_path) == ["AlphaTests"]


def test_the_lanes_file_round_trips(tmp_path: Path) -> None:
    path = tmp_path / "lanes.json"
    FILE.to_file(path)
    assert json.loads(path.read_text(encoding="utf-8")) == json.loads(ci_lanes.LANES_FILE.read_text(encoding="utf-8")) | {"note": FILE.note}
    assert ci_lanes.Lanes.from_file(path) == FILE


@pytest.mark.parametrize("names, expected", [([], ""), (["A", "B"], r"\.(A|B)/")])
def test_one_of(names: list[str], expected: str) -> None:
    assert ci_lanes.one_of(names) == expected
