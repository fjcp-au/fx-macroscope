"""
Tests for the GitHub mode of swift-test and make-app (094501, macs-3): the default run goes to ci.yml, local true stays on the Mac,
and a release or a finished run's app is downloaded, checked and put where make-app puts its own.
"""

from __future__ import annotations

import importlib.util
import json
import re
import subprocess
import sys
from pathlib import Path
from types   import ModuleType
from typing  import Any

import pytest

ROOT:     Path = Path(__file__).resolve().parents[2]
REPORTED: Path = ROOT / ".microspace" / "reported-scripts"
SIGNED:   str  = "Authority=FXMacroscope"

# as the harness runs a script: its own folder on the path, for _github and _build_slot
if str(REPORTED) not in sys.path:
    sys.path.append(str(REPORTED))


def load(name: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name.replace("-", "_") + "_224501", REPORTED / f"{name}.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


swift_test = load("swift-test")
make_app   = load("make-app")


def sibling_github() -> Path | None:
    return next((each / "fx-scopekit" / ".microspace" / "reported-scripts" / "_github.py"
                 for each in ROOT.parents[:3] if (each / "fx-scopekit" / ".microspace" / "reported-scripts" / "_github.py").is_file()), None)


def test_github_helper_is_scopekits_apart_from_the_repo() -> None:
    owner = sibling_github()
    if owner is None:
        pytest.skip("fx-scopekit is not checked out beside this repo")

    ours   = (REPORTED / "_github.py").read_text(encoding="utf-8")
    theirs = owner.read_text(encoding="utf-8").replace("fjcp-au/fx-scopekit", "fjcp-au/fx-macroscope")
    assert ours == theirs


def ci_steps() -> list[dict[str, Any]]:
    import yaml

    workflow = yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))
    return workflow["jobs"]["check"]["steps"]


def skip_names() -> list[str]:
    script = (ROOT / "scripts" / "test-skips").read_text(encoding="utf-8")
    line   = next(each for each in script.splitlines() if each.strip().startswith("for name in "))
    return line.strip().removeprefix("for name in ").removesuffix("; do").split()


def ci_job(name: str) -> dict[str, Any]:
    import yaml

    return yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))["jobs"][name]


def test_the_check_job_is_one_lane_per_matrix_entry_from_the_plan_job() -> None:
    check = ci_job("check")
    assert check["needs"] == "plan"
    assert check["strategy"]["fail-fast"] is False
    assert check["strategy"]["matrix"]["include"] == "${{ fromJSON(needs.plan.outputs.matrix) }}"
    assert "ci-lanes.py" in "".join(each.get("run", "") for each in ci_job("plan")["steps"])


def test_only_the_rest_lane_makes_the_app() -> None:
    spec = importlib.util.spec_from_file_location("ci_lanes_124657_mode", ROOT / "scripts" / "ci-lanes.py")
    assert spec and spec.loader
    ci_lanes = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = ci_lanes
    spec.loader.exec_module(ci_lanes)

    assert ci_lanes.CHUNKS == swift_test.SUITE_CHUNKS

    rest   = ci_lanes.REST
    filter = ci_lanes.Lanes.from_file(ci_lanes.LANES_FILE).plan("x")[0]["name"]
    steps  = {each["name"]: each for each in ci_steps() if "name" in each}
    assert all(steps[each]["if"] == f"${{{{ matrix.name == '{rest}' }}}}" for each in ("Build the debug app", "Zip the app"))

    save = next(each for each in ci_steps() if each.get("uses", "").endswith("build-reuse/save"))
    assert save["if"] == f"${{{{ matrix.name == '{rest}' || matrix.name == '{filter}' }}}}"


def test_ci_has_the_steps_the_live_diagram_matches_on_in_order() -> None:
    names = [each["name"] for each in ci_steps() if "name" in each]
    wanted = ["Resolve packages", "Build", "Tests", "Suites run alone",
              "Fail if any test step failed", "Keep the pictures the outside tests drew", "Build the debug app", "Zip the app"]
    assert [each for each in names if each in wanted] == wanted


def test_restore_and_save_use_the_same_cache_key() -> None:
    prefixes = {kind: re.search(r'echo "prefix=([^"]+)"', (ROOT / ".github" / "actions" / "build-reuse" / kind / "action.yml")
                                .read_text(encoding="utf-8")) for kind in ("restore", "save")}
    assert all(prefixes.values())
    assert prefixes["restore"].group(1) == prefixes["save"].group(1)


def test_the_build_is_a_top_level_step_between_the_restore_and_the_save() -> None:
    import yaml

    jobs = yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))["jobs"]
    for job in ("check", "cache"):
        marks = [each.get("name") or each["uses"].rsplit("/", 1)[-1] for each in jobs[job]["steps"]]
        order = [each for each in marks if each in ("restore", "Resolve packages", "Build", "save")]
        assert order == ["restore", "Resolve packages", "Build", "save"], job
    check = [each.get("name") or each["uses"].rsplit("/", 1)[-1] for each in jobs["check"]["steps"]]
    assert check.index("save") < check.index("Tests")
    for kind in ("restore", "save"):
        assert (ROOT / ".github" / "actions" / "build-reuse" / kind / "action.yml").is_file()


def test_a_failed_test_step_lets_the_next_run_and_the_last_step_fails() -> None:
    steps = {each["name"]: each for each in ci_steps() if "name" in each}
    tests = [steps[each] for each in ("Tests", "Suites run alone")]
    assert all(each["continue-on-error"] is True and "!cancelled()" in each["if"] for each in tests)
    assert "failure" in steps["Fail if any test step failed"]["run"]


def test_ci_skips_exactly_the_tests_the_docs_list() -> None:
    names  = skip_names()
    docs   = (ROOT / "docs" / "testing.md").read_text(encoding="utf-8")
    skipped = docs.split("**Skipped on the runner, with the cause**")[1].split("**Not skipped, under diagnosis:**")[0]
    listed  = set(re.findall(r"`(\w+)`", skipped))
    assert names
    assert set(names) == listed


def test_each_skipped_name_matches_one_test_only() -> None:
    names = skip_names()
    funcs = [each for path in (ROOT / "Tests").rglob("*.swift")
             for each in re.findall(r"\bfunc (\w+)\(", path.read_text(encoding="utf-8"))]
    assert 'echo "$name\\\\("' in (ROOT / "scripts" / "test-skips").read_text(encoding="utf-8")
    for name in names:
        assert funcs.count(name) == 1, name


def test_the_skip_script_prints_one_skip_word_pair_per_name_while_the_binaries_are_missing(tmp_path: Path) -> None:
    done = subprocess.run([str(ROOT / "scripts" / "test-skips")], env={"HOME": str(tmp_path), "PATH": "/usr/bin:/bin"},
                          capture_output=True, text=True, check=True)
    lines = done.stdout.splitlines()
    assert lines[0::2] == ["--skip"] * len(skip_names())
    assert lines[1::2] == [f"{each}\\(" for each in skip_names()]


def test_the_skip_script_prints_nothing_when_both_binaries_are_installed(tmp_path: Path) -> None:
    bin_dir = tmp_path / ".cargo" / "bin"
    bin_dir.mkdir(parents=True)
    for each in ("fx-macroharness", "fx-microtoolbox"):
        (bin_dir / each).write_text("#!/bin/sh\n", encoding="utf-8")
        (bin_dir / each).chmod(0o755)
    done = subprocess.run([str(ROOT / "scripts" / "test-skips")], env={"HOME": str(tmp_path), "PATH": "/usr/bin:/bin"},
                          capture_output=True, text=True, check=True)
    assert done.stdout == ""


def test_ci_yml_is_valid_yaml_with_the_two_inputs_and_a_whole_run_name() -> None:
    """
    GitHub refused an unquoted `: ` in run-name (a3192ed), and the text tests above could not see it
    """
    import yaml

    workflow = yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))
    inputs   = workflow[True]["workflow_dispatch"]["inputs"]
    assert set(inputs) == {"suite", "filter", "no-cache"}
    assert inputs["suite"]["options"] == ["check", "release", "cache"]
    assert "inputs.filter" in workflow["run-name"] and " filter: {0}" in workflow["run-name"]


class FakeRun:
    made: list[FakeRun] = []

    def __init__(self, root: Path, suite: str | None = None, tag: str | None = None, filter: str | None = None,
                 sent_back: Any = None) -> None:
        self.root, self.suite, self.tag, self.filter = root, suite, tag, filter
        self.calls: list[tuple[str, ...]] = []
        FakeRun.made.append(self)

    def execute(self) -> int:
        return 0


@pytest.fixture(autouse=True)
def fresh_fakes() -> None:
    FakeRun.made = []


class TestSwiftTest:
    def test_split_local_takes_the_flag_out_and_the_outside_suite_is_local(self) -> None:
        assert swift_test.split_local(["--item", "none", "--local", "true"]) == (["--item", "none"], True)
        assert swift_test.split_local(["--item", "none"]) == (["--item", "none"], False)
        assert swift_test.split_local(["--outside", "true"]) == (["--outside", "true"], True)

    def test_the_default_dispatches_suite_check_for_the_callers_checkout(self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        monkeypatch.setenv("MICA_CWD", str(tmp_path))
        monkeypatch.setattr(swift_test, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.setattr(swift_test, "FilteredGitHubRun", FakeRun)
        monkeypatch.setattr(sys, "argv", ["swift-test"])
        assert swift_test.main() == 0
        assert (FakeRun.made[0].root, FakeRun.made[0].suite) == (tmp_path, "check")

    def test_a_filter_goes_to_the_github_run(self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
        (tmp_path / "Package.swift").write_text("", encoding="utf-8")
        monkeypatch.setenv("MICA_CWD", str(tmp_path))
        monkeypatch.setattr(swift_test, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.setattr(swift_test, "FilteredGitHubRun", FakeRun)
        monkeypatch.setattr(sys, "argv", ["swift-test", "--filter", "Foo|Bar"])
        assert swift_test.main() == 0
        assert FakeRun.made[0].filter == "Foo|Bar"

    def test_a_filtered_run_dispatches_the_filter_and_wants_only_filtered_runs(self, tmp_path: Path) -> None:
        calls: list[list[str]] = []

        def command(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
            calls.append(argv)
            return subprocess.CompletedProcess(argv, 0, "", "")

        filtered = swift_test.FilteredGitHubRun(root=tmp_path, command=command, suite="check", filter="Foo|Bar")
        filtered.gh("workflow", "run", "ci.yml", "--ref", "b", "-f", "suite=check")
        filtered.gh("run", "list", "--limit", "5")
        assert calls[0][:9] == ["gh", "workflow", "run", "ci.yml", "--ref", "b", "-f", "suite=check", "-f"]
        assert calls[0][9] == "filter=Foo|Bar"
        assert "filter=Foo|Bar" not in calls[1]
        assert filtered.is_wanted({"displayTitle": "ci [check] filter: Foo|Bar"})
        assert not filtered.is_wanted({"displayTitle": "ci [check] filter: Foo"})
        assert not filtered.is_wanted({"displayTitle": "ci [check]"})
        plain = swift_test.FilteredGitHubRun(root=tmp_path, command=command, suite="check")
        assert plain.is_wanted({"displayTitle": "ci [check]"})
        assert not plain.is_wanted({"displayTitle": "ci [check] filter: Foo|Bar"})

    def test_no_other_input_may_be_passed(self, tmp_path: Path) -> None:
        from _github import RunRefused

        run = swift_test.FilteredGitHubRun(root=tmp_path, command=lambda argv, cwd: subprocess.CompletedProcess(argv, 0, "", ""), filter="X")
        with pytest.raises(RunRefused):
            run.gh("workflow", "run", "ci.yml", "-f", "other=1")

    def test_a_checkout_that_fits_nothing_is_refused(self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(swift_test, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.setattr(sys, "argv", ["swift-test", "--root", str(tmp_path / "elsewhere")])
        assert swift_test.main() == 2
        assert "error:" in capsys.readouterr().out


class FakeGitHub:
    """
    Stands in for GitHubRun: records what the app script asks of it
    """
    git_tags:   str            = "v1.2.3\n"
    run:        dict[str, Any] = {"databaseId": 7, "status": "completed", "conclusion": "success", "url": "https://run/7",
                                  "displayTitle": "ci [release]"}
    asked:      list[Any]      = []

    def __init__(self, root: Path, suite: str | None = None, tag: str | None = None) -> None:
        self.root, self.suite, self.tag = root, suite, tag

    def git(self, *args: str) -> str:
        return FakeGitHub.git_tags

    def to_pushed_commit(self) -> tuple[str, str]:
        return "abc1234", self.tag or "main"

    def to_run(self, commit: str, ref: str) -> dict[str, Any]:
        FakeGitHub.asked.append(("to_run", self.suite, self.tag, ref))
        return FakeGitHub.run

    def wait_for(self, run: dict[str, Any]) -> dict[str, Any]:
        return run

    def gh(self, *args: str, check: bool = True) -> str:
        FakeGitHub.asked.append(("gh", *args))
        return '{"databaseId": 9, "status": "completed", "conclusion": "success", "url": "https://run/9", "displayTitle": "ci [check]"}'

    def download(self, run: dict[str, Any], destination: Path, name: str | None = None) -> None:
        FakeGitHub.asked.append(("download", run["databaseId"], name))
        destination.mkdir(parents=True)
        (destination / "app.zip").write_bytes(b"zip")

    def to_failure_log(self, run: dict[str, Any]) -> str:
        return "the failed lines"


class FakeTool:
    def __init__(self, signer: str = SIGNED, verified: int = 0, running: str = "") -> None:
        self.signer, self.verified, self.running = signer, verified, running
        self.seen: list[list[str]] = []

    def __call__(self, argv: list[str]) -> subprocess.CompletedProcess[str]:
        self.seen.append(argv)
        match argv[0].rsplit("/", 1)[-1], argv[1:2]:
            case "ditto", _:
                (Path(argv[-1]) / "FXMacroscope.app").mkdir(parents=True)
                return subprocess.CompletedProcess(argv, 0, "", "")
            case "codesign", ["--verify"]:
                return subprocess.CompletedProcess(argv, self.verified, "", "bad seal")
            case "codesign", _:
                return subprocess.CompletedProcess(argv, 0, "", f"Identifier=x\n{self.signer}\n")
            case _:
                return subprocess.CompletedProcess(argv, 0, self.running, "")


@pytest.fixture
def root(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    FakeGitHub.asked      = []
    FakeGitHub.git_tags   = "v1.2.3\n"
    FakeGitHub.run        = {"databaseId": 7, "status": "completed", "conclusion": "success", "url": "https://run/7", "displayTitle": "ci [release]"}
    (tmp_path / "Package.swift").write_text("", encoding="utf-8")
    monkeypatch.setenv("MICA_CWD", str(tmp_path))
    return tmp_path


def app(root: Path, tool: FakeTool, run_id: str | None = None) -> Any:
    return make_app.GitHubApp(root=root, run_id=run_id, tool=tool, github=FakeGitHub)


class TestMakeAppArguments:
    @pytest.mark.parametrize("argv", [[], ["--item", "none"], ["--release", "true", "--local", "true", "--item", "none"],
                                      ["--preview", "x", "--release", "true"], ["--release", "false"]])
    def test_a_build_on_this_mac_is_not_github(self, argv: list[str], root: Path) -> None:
        assert make_app.GitHubApp.from_argv(argv, root) is None

    @pytest.mark.parametrize("argv, run_id", [(["--release", "true"], None), (["--run", "123"], "123"), (["--release", "true", "--run", "5"], "5")])
    def test_a_release_or_a_run_is_github(self, argv: list[str], run_id: str | None, root: Path) -> None:
        found = make_app.GitHubApp.from_argv(argv, root)
        assert found is not None and found.run_id == run_id and found.root == root

    def test_a_checkout_that_fits_nothing_is_refused(self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(make_app, "WORKSPACE_ROOT", tmp_path)
        monkeypatch.setenv("MICA_CWD", "/nowhere/at/all")
        monkeypatch.setattr(sys, "argv", ["make-app", "--release", "true"])
        assert make_app.main() == 2
        assert "ERROR:" in capsys.readouterr().err

    def test_a_run_id_must_be_digits(self, root: Path) -> None:
        with pytest.raises(SystemExit):
            make_app.GitHubApp.from_argv(["--run", "abc"], root)


class TestMakeAppRelease:
    def test_a_release_on_its_tag_is_downloaded_checked_and_put_in_place(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        tool = FakeTool()
        assert app(root, tool).execute() == 0
        assert ("to_run", "release", "v1.2.3", "v1.2.3") in FakeGitHub.asked
        assert ("download", 7, "FXMacroscope") in FakeGitHub.asked
        assert (root / "tmp" / "FXMacroscope.app").is_dir()
        assert not (root / "tmp" / "github-run-7").exists()
        assert "signed by FXMacroscope" in capsys.readouterr().out

    def test_no_release_tag_at_head_is_refused(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        FakeGitHub.git_tags = "other\n"
        assert app(root, FakeTool()).execute() == 2
        assert "no release tag" in capsys.readouterr().out

    def test_a_release_not_signed_by_fxmacroscope_is_refused(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        assert app(root, FakeTool(signer="Signature=adhoc")).execute() == 2
        assert "must be signed by FXMacroscope" in capsys.readouterr().out
        assert not (root / "tmp" / "FXMacroscope.app").exists()

    def test_a_bad_seal_is_refused(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        assert app(root, FakeTool(verified=1)).execute() == 2
        assert "the signature check failed" in capsys.readouterr().out

    def test_a_running_bundle_is_never_replaced(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        target = root / "tmp" / "FXMacroscope.app"
        target.mkdir(parents=True)
        assert app(root, FakeTool(running=f"12 {target}/Contents/MacOS/fx-macroscope")).execute() == 2
        assert "is running" in capsys.readouterr().out
        assert not FakeGitHub.asked[-1:] == [("download", 7, "FXMacroscope")]

    def test_a_replaced_bundle_is_swapped_for_the_new_one(self, root: Path) -> None:
        target = root / "tmp" / "FXMacroscope.app"
        (target / "old").mkdir(parents=True)
        assert app(root, FakeTool()).execute() == 0
        assert not (target / "old").exists()

    def test_a_run_still_going_says_to_run_again(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        FakeGitHub.run = {**FakeGitHub.run, "status": "in_progress", "conclusion": None}
        assert app(root, FakeTool()).execute() == 5
        assert "run the same tool again" in capsys.readouterr().out

    def test_a_failed_run_prints_its_log(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        FakeGitHub.run = {**FakeGitHub.run, "conclusion": "failure"}
        assert app(root, FakeTool()).execute() == 1
        assert "the failed lines" in capsys.readouterr().out

    def test_a_zip_missing_from_the_run_is_refused(self, root: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
        monkeypatch.setattr(FakeGitHub, "download", lambda self, run, destination, name=None: destination.mkdir(parents=True))
        assert app(root, FakeTool()).execute() == 2
        assert "no app zip" in capsys.readouterr().out

    def test_a_zip_with_no_app_is_refused(self, root: Path, capsys: pytest.CaptureFixture[str]) -> None:
        class Empty(FakeTool):
            def __call__(self, argv: list[str]) -> subprocess.CompletedProcess[str]:
                if argv[0].endswith("ditto"):
                    Path(argv[-1]).mkdir(parents=True)
                    return subprocess.CompletedProcess(argv, 0, "", "")
                return super().__call__(argv)

        assert app(root, Empty()).execute() == 2
        assert "no .app" in capsys.readouterr().out


class TestMakeAppRun:
    def test_a_check_runs_debug_app_goes_to_the_dev_bundle_with_any_signature(self, root: Path) -> None:
        assert app(root, FakeTool(signer="Signature=adhoc"), run_id="9").execute() == 0
        assert ("gh", "run", "view", "9", "--json", make_app.RUN_FIELDS) in FakeGitHub.asked
        assert ("download", 9, "FXMacroscope-dev") in FakeGitHub.asked
        assert (root / "tmp" / "FXMacroscope-dev.app").is_dir()
        assert not (root / "tmp" / "FXMacroscope.app").exists()


def test_host_tool_runs_a_command() -> None:
    assert make_app.host_tool(["/bin/echo", "hi"]).stdout == "hi\n"


class TestSentBackCancelsTheRun:
    RUNNING: dict[str, Any] = {"databaseId": 7, "status": "in_progress", "conclusion": None, "url": "https://run/7",
                              "headBranch": "main", "createdAt": "2026-12-30T03:50:00Z"}

    def github(self, tmp_path: Path, answers: list[bool], calls: list[list[str]], asked_since: list[Any] | None = None) -> Any:
        import _github

        def command(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
            calls.append(argv)
            return subprocess.CompletedProcess(argv, 0, json.dumps(self.RUNNING), "")

        asked = iter(answers)
        return _github.GitHubRun(root=tmp_path, command=command, sleep=lambda seconds: None,
                                  sent_back=lambda since: (asked_since.append(since) if asked_since is not None else None) or next(asked))

    def test_a_send_back_cancels_the_run_and_says_so(self, tmp_path: Path) -> None:
        calls: list[list[str]] = []
        run = self.github(tmp_path, [True], calls).wait_for({**self.RUNNING, "started": True})
        assert run["sent_back"]
        assert calls == [["gh", "run", "cancel", "7", "--repo", "fjcp-au/fx-macroscope"]]

    def test_the_answer_is_asked_about_the_runs_own_start_time(self, tmp_path: Path) -> None:
        since: list[Any] = []
        self.github(tmp_path, [True], [], since).wait_for({**self.RUNNING, "started": True})
        assert since == ["2026-12-30T03:50:00Z"]

    def test_a_found_run_on_another_branch_is_left_running(self, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        calls = self.executed(tmp_path, "other-branch")
        assert calls == []
        assert "left running" in capsys.readouterr().out

    def test_a_found_run_on_the_checkouts_branch_is_cancelled(self, tmp_path: Path) -> None:
        calls = self.executed(tmp_path, "fix/mine")
        assert calls[0][1:3] == ["run", "cancel"]

    def executed(self, tmp_path: Path, run_branch: str) -> list[list[str]]:
        calls: list[list[str]] = []
        github = self.github(tmp_path, [True], calls)
        object.__setattr__(github, "to_pushed_commit", lambda: ("abc", "fix/mine"))
        object.__setattr__(github, "to_run", lambda commit, branch: {**self.RUNNING, "headBranch": run_branch})
        assert github.execute() == 6
        return calls

    def test_the_send_back_note_has_one_text_in_both_helpers(self) -> None:
        import _build_slot
        import _github

        assert (_github.SENT_BACK_NOTE, _github.SENT_BACK_EXIT) == (_build_slot.SENT_BACK_NOTE, _build_slot.SENT_BACK_CODE)

    def test_no_send_back_keeps_waiting_until_the_run_ends(self, tmp_path: Path) -> None:
        import _github

        done = {**self.RUNNING, "status": "completed", "conclusion": "success"}
        calls: list[list[str]] = []

        def command(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
            calls.append(argv)
            return subprocess.CompletedProcess(argv, 0, json.dumps(done), "")

        github = _github.GitHubRun(root=tmp_path, command=command, sleep=lambda seconds: None, sent_back=lambda since: False)
        run = github.wait_for(self.RUNNING)
        assert run["status"] == "completed"
        assert all(call[1:3] != ["run", "cancel"] for call in calls)

    def test_a_cancel_that_fails_is_said_and_still_a_send_back(self, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        import _github

        def command(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(argv, 1, "", "no network")

        github = _github.GitHubRun(root=tmp_path, command=command, sleep=lambda seconds: None, sent_back=lambda since: True)
        assert github.wait_for({**self.RUNNING, "started": True})["sent_back"]
        assert "could not be cancelled" in capsys.readouterr().out

    def test_execute_exits_with_the_send_back_code_and_not_the_replaced_run_message(self, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
        import _github

        github = self.github(tmp_path, [True], [])
        object.__setattr__(github, "to_pushed_commit", lambda: ("abc", "main"))
        object.__setattr__(github, "to_run", lambda commit, branch: self.RUNNING)
        assert github.execute() == _github.SENT_BACK_EXIT
        out = capsys.readouterr().out
        assert "item was sent back" in out and "replaced" not in out
