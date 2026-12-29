"""
Plans a ci.yml run's lanes of test suites (124657) and re-balances them from a run's log.
Standard library only, 3.9-safe: the plan job runs it with the runner's own python3.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass
from pathlib     import Path

ROOT:       Path = Path(__file__).resolve().parent.parent
LANES_FILE: Path = ROOT / ".github" / "ci-lanes.json"
TESTS_DIR:  Path = ROOT / "Tests"
REST:       str  = "rest"
# the rest lane runs its suites in letter chunks, one after another: one whole run starves the run loop (224501)
CHUNKS:     list[str] = [r"\.[A-C]", r"\.[D-L]", r"\.[M-R]", r"\.[S-Z]"]
GATE_LINE:  re.Pattern[str] = re.compile(r"gate-held (\w+) ([0-9.]+)")
SUITE_DECL: re.Pattern[str] = re.compile(r"(?:final\s+|private\s+|fileprivate\s+|package\s+|public\s+)*(?:struct|class|enum|actor)\s+(\w+)")


@dataclass(frozen=True)
class Lanes:
    note:  str
    alone: list[str]
    lanes: list[dict]

    @classmethod
    def from_file(cls, path: Path) -> Lanes:
        data = json.loads(path.read_text(encoding="utf-8"))
        return cls(data["note"], data["alone"], data["lanes"])

    def to_file(self, path: Path) -> None:
        lines = [f'  "note": {json.dumps(self.note)},',
                 f'  "alone": {json.dumps(self.alone)},',
                 '  "lanes": [']
        entries = [f'    {{"name": {json.dumps(lane["name"])}, "suites": {json.dumps(lane["suites"])}}}' for lane in self.lanes]
        lines.append(",\n".join(entries))
        lines += ["  ]"]
        path.write_text("{\n" + "\n".join(lines) + "\n}\n", encoding="utf-8")

    def listed(self) -> list[str]:
        return [name for lane in self.lanes for name in lane["suites"]]

    def plan(self, filter: str) -> list[dict[str, str]]:
        if filter:
            return [{"name": "filter", "filter": filter, "chunks": filter, "skip": "", "alone": ""}]
        listed = self.listed()
        entries = [{"name": lane["name"], "filter": one_of(lane["suites"]), "chunks": one_of(lane["suites"]), "skip": one_of(self.alone), "alone": ""}
                   for lane in self.lanes]
        entries.append({"name": REST, "filter": ".", "chunks": "\n".join(CHUNKS), "skip": one_of(listed + self.alone), "alone": "|".join(self.alone)})
        return entries


def one_of(names: list[str]) -> str:
    return r"\.(" + "|".join(names) + ")/" if names else ""


def gated_suites(tests: Path) -> list[str]:
    """
    The suites that carry `.outsideWindows` or `.aloneWithTheWindowTests`: the ones that wait at the gate.
    """
    found: list[str] = []
    for path in sorted(tests.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for attribute in re.finditer(r"@Suite\b", text):
            start = text.find("(", attribute.end())
            if start < 0 or text[attribute.end():start].strip():
                continue
            end = start
            depth = 0
            for end in range(start, len(text)):
                depth += text[end] == "("
                depth -= text[end] == ")"
                if depth == 0:
                    break
            if re.search(r"outsideWindows|aloneWithTheWindowTests", text[start:end + 1]):
                found.append(SUITE_DECL.search(text, end).group(1))
    return found


def hold_times(log: str) -> dict[str, float]:
    held: dict[str, float] = {}
    for name, seconds in GATE_LINE.findall(log):
        held[name] = held.get(name, 0.0) + float(seconds)
    return held


def rebalance(current: Lanes, gated: list[str], held: dict[str, float], count: int = 4) -> tuple[Lanes, list[str]]:
    """
    Greedy packing: the largest suite to the lightest lane. A suite with no time in the log
    counts as the mean of those that have one, and is named in a warning.
    """
    warnings: list[str] = []
    packable = [name for name in gated if name not in current.alone]
    known    = [held[name] for name in packable if name in held]
    mean     = sum(known) / len(known) if known else 1.0
    weight   = {name: held.get(name, mean) for name in packable}
    warnings += [f"no hold time in the log for {name}; counted as the mean {mean:.1f} s" for name in packable if name not in held]
    target   = sum(weight.values()) / count
    warnings += [f"{name} holds the gate {weight[name]:.1f} s, over a lane's {target:.1f} s: the run is as long as it"
                 for name in packable if weight[name] > target]
    lanes: list[dict] = [{"name": f"lane-{n + 1}", "suites": [], "load": 0.0} for n in range(count)]
    for name in sorted(packable, key=lambda each: (-weight[each], each)):
        lightest = min(lanes, key=lambda lane: lane["load"])
        lightest["suites"].append(name)
        lightest["load"] += weight[name]
    for lane in lanes:
        lane["suites"].sort()
    note = "Balanced from a run's gate-held lines (scripts/ci-lanes.py --rebalance); suites on no lane run in the rest lane."
    return Lanes(note, current.alone, [{"name": lane["name"], "suites": lane["suites"]} for lane in lanes]), warnings


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--filter",    default="", help="a swift test --filter regex: one lane, no skips")
    parser.add_argument("--rebalance", metavar="LOG", help="rewrite the lanes file from a run's log")
    args = parser.parse_args(argv)
    lanes = Lanes.from_file(LANES_FILE)
    if args.rebalance:
        new, warnings = rebalance(lanes, gated_suites(TESTS_DIR), hold_times(Path(args.rebalance).read_text(encoding="utf-8")))
        new.to_file(LANES_FILE)
        for warning in warnings:
            print(f"warning: {warning}", file=sys.stderr)
        return 0
    print("matrix=" + json.dumps(lanes.plan(args.filter), separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
