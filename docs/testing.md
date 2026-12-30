# Testing and building on GitHub

- **Covers:** `.github/workflows/ci.yml`, signing, and what stays off the runner
- **Leaves to others:** the route to a public repo and `ci-run` (arch's 132229); the design is arch's 094501


## The workflow

- **Started by hand only** (`workflow_dispatch`), never on a push; label `xcode-27`, `DEVELOPER_DIR` pinned
- **Input `suite`:** `check` (the default), `release` or `cache`
- **`check`:** ssh to localhost on (a verbose `ssh` check in the log), then both suites (`FX_MACROSCOPE_OUTSIDE_TESTS=1`, `FX_MACROSCOPE_REQUIRE_SSH=1`), then `scripts/make-app debug`; the app goes up as a `ditto` zip, kept 7 days
- **The build is reused (111103):** two composite actions in `.github/actions/build-reuse/` bracket the build steps
  - **`restore`:** takes the nearest earlier `tmp/swift-build` from Actions' cache (key: Xcode path, `Package.resolved` hash, commit), then puts each unchanged file's saved date back (`scripts/restore-mtimes.py`, by SHA-256)
  - **The build:** `Resolve packages` and `Build` are top-level steps of the job, so the live diagram sees the build time in the `Build` step (a composite action shows as one step)
  - **`save`:** records the dates and saves the folder, right after `Build`
  - **A failing build is never saved;** `release` never restores
  - **Input `no-cache`:** true skips the restore, for a suspected bad cache; `github-run` can't pass it, so it is set on the Actions page
  - **Suite `cache`:** build and save only, no tests; start it on `main` after a merge (`github-run start --repo fx-macroscope --ref main --suite cache`), since a branch reads only its own entries and `main`'s
  - **Entries** unused for 7 days are dropped; the repository's limit is 10 GB
- **The tests run in five lanes, side by side on five Macs** (124657): the window-test suites wait one at a time at `OutsideWindowGate`, so one Mac spent 12 minutes on them
  - **`.github/ci-lanes.json`** lists four lanes of suites and the suites that run alone; the fifth lane, `rest`, runs every suite no lane names, so a new suite is never dropped, and runs the alone suites after its main pass
  - **`scripts/ci-lanes.py`** makes the job matrix; a run with a `filter` is one lane on one Mac
  - **The `rest` lane runs in four letter chunks,** one after another (`CHUNKS` in `ci-lanes.py`): run as one `swift test` it starved the run loop, and the viewer and mover tests timed out (first five-Mac run 52540386198, 224501)
  - **Each lane** restores the saved build and runs only its suites; the run fails if any lane fails
  - **Re-balance:** each test case prints `gate-held <suite> <seconds>` when it leaves the gate; save a run's log and run `scripts/ci-lanes.py --rebalance LOG`, which rewrites the lanes by greedy packing and warns of a suite longer than a lane
  - **A new window-test suite** (`.outsideWindows`) must be placed in a lane or the alone list: `test_ci_lanes.py` fails until it is
  - **`swift-test`'s `SUITE_CHUNKS`** (four letter chunks) stay for the Mac's own `local` runs; the first GitHub run (52184422323) had failed tests on their time limits when everything ran in one go (224501)
  - **No step builds:** each lane's test step runs `swift test --skip-build`; `Build` is the restore and the build before it (113010)
  - **The skip list** is `scripts/test-skips`, called by each lane's test step
- **`release`:** on a tag `v*` only (a release run on another ref fails); the one job that names `environment: signing`; `scripts/make-app release`, zipped the same way
- **The zip:** an artifact loses the executable bit, so the app is zipped with `ditto -c -k --keepParent`


## Left off the runner

- **`FX_MACROSCOPE_FRONT_TESTS`:** run by hand at a release
- **`FX_MACROSCOPE_E2E`:** needs the real MICA
- **A test the runner can't pass:** list it here, and run it on the Mac only
- **Skipped on the runner, with the cause** (a script test checks that `ci.yml` skips exactly these names): the five viewer end-to-end tests, `aChangeReloadsADeletionSaysSoAndTheFileComingBackShowsAgain`, `anHtmlPageIsServedThroughTheSessionWithNothingElseInReach`, `aSecondOpenShowsTheSameViewerAndOnlyClosingEndsIt`, `eachFormatArrivesAndIsDrawn` and `whatCantBeShownSaysWhy`
  - **Cause:** they run the installed `fx-macroharness` and `fx-microtoolbox`, which the runner doesn't have ("timed out waiting for the harness's hello to list viewers")
  - **Not impossible:** the step "Install fx-microtoolbox and fx-macroharness from their public releases" downloads each one's latest release (tarball and SHA256SUMS, checked) into `~/.cargo/bin`
  - **Skip:** applies only while either binary is missing
  - **Released:** fx-macroharness 1.237.0 is public on GitHub (item 050514), with the tarball and SHA256SUMS the step reads
  - **Without a release:** the step warns, and the five stay skipped
  - **Run:** 5 of 5 passed on GitHub at 107eb5e (run 52239940514)
- **Not skipped, under diagnosis:** each stays in the run, so its log shows the cause
  - **Fixed by the runner's setup:** the step "Set the screen and scroll bars as on the Mac" raises the screen to 1920x1080; run 52202339081 then passed the divider and header tests, the width test and `theApprovalsSceneIsDrawn`
  - **Fixed in the test:** `aRunningCallTurnsItsSpinner`; the runner has Reduce Motion on, so the spinner stood still; the test now sets its own
  - **Why the screen mattered:** the runner has one "Apple Virtual" screen of 1024x768 at scale 1, with overlay scroll bars; tests make windows 1600 wide and a window is cut to the screen
  - **The 17 pt misses** (`theWholePaneFits`) passed in run 52202339081; whether the screen or the scroll bar setting fixed them is not known
  - **Run 52205864980, the chip test:** the picture the runner saved showed the cause; the test was stale, not the runner
    - it read the tag (grey) at 4 pt in, where the code now draws the tag, not the cell fill
    - a failed call is a plain cell (its red cross is the only sign) and a clicked cell looks the same hovered
    - the test now counts red pixels in the mark's box, and expects a clicked cell to ignore hover
  - **Follow test (run 52218485485, full run at 4869fd6):** the latest call's field was missing right after Follow, and the test took 145 s; it now polls up to 20 s for the field and its scroll, and `OutsideToolCallsPaneTests` joins the suites that run alone
  - **Run-loop suites alone:** `QuitAfterWaitTests` and `OutsideFavouriteClickTests` (and later `OutsideToolCallsPaneTests`) now run alone, in the `rest` lane after its main pass; in run 52209599778 `QuitAfterWaitTests` passed (it hit its 2 minute limit beside other suites), so their timers starved
  - **Run 52209599778, banner divider:** the saved picture shows the list beside the divider has striped rows (30 and 46); the divider (52) is within the test's tolerance of a 46 stripe; the test now looks at several heights
  - **Run 52209599778, the other tests:**
    - the double-click test posts its events from a timer; a slow runner ticked it late and the events were never dispatched, so the pump now runs until the last release is handled
    - the Follow test slept a fixed 300 ms for the scroll; it now waits up to 10 s
  - **`aLineRunsDownFavouritesEdge`, light appearance:** the line is there (a 1 pt strip of #ebebeb, run 52214412129), but only 5 levels off the #f0f0f0 Favourites column, under the test's `seen` limit; the test now asks a small difference from Favourites (`faint`) and the full one from the list; not yet run on the runner after this
  - **Timing:** the two `WindowHarnessTests` that failed in earlier runs passed in the last two


## Signing

- **Identity:** a self-signed `FXMacroscope` certificate, no person's name, no Developer ID
- **`scripts/sign-app`:** the one signing step, used by `scripts/make-app`; ad hoc when the identity is missing or can't sign; verifies with `codesign --verify --deep --strict`
- **`scripts/make-signing-cert`:** makes the certificate once, imports it into the login keychain, sets `SIGNING_CERTIFICATE_P12` and `SIGNING_CERTIFICATE_PASSWORD` in the `signing` environment, then deletes the `.p12`; it raises a Keychain prompt, so run it only on the human's "ready"
- **Order of identities:** `FXMacroscope`, then the owner's Apple Development identity, then ad hoc; the Apple Development step is macs-1's stopgap, and macs-2 removes it
- **The release job refuses ad hoc:** `SIGN_APP_REQUIRE_IDENTITY=1` makes `sign-app` fail, and a step checks `Authority=FXMacroscope`
- **The `signing` environment** is made by `make-signing-cert` if missing, before it touches the keychain
- **On the runner:** `.github/actions/import-signing-certificate/` imports it into a temporary keychain; the `release` job deletes the keychain at the end, even after a failure
- **The `signing` environment:** deployment branches `main` and tags `v*`; `check` sees no secret


## Copies kept for the runner

- **`Tests/fx-macroscope-tests/Fixtures/stand-in-mica.py`:** a copy of fx-scopekit's, since the runner has no sibling checkout
- **`scripts/tests/test_fixture_copies.py`:** fails when it drifts; skips where fx-scopekit is absent


## Build numbers

- **`scripts/build-base`:** a whole number added to the commit count by `scripts/stamp-version`
- **At the switch to a fresh history:** it is set to the old repo's commit count, so build numbers keep rising



## The scripts' GitHub mode

- **`swift-test`:** by default dispatches `ci.yml`, suite `check`, for the pushed commit, waits, and prints the end of a failure's log
  - **no `item` or `priority` needed,** and no build slot
  - **refuses** uncommitted or unpushed work
  - **`filter`:** passed to `ci.yml`'s `filter` input; the run is titled `ci [check] filter: <regex>` (so a run of another filter is never taken for it) and only runs `swift test --filter` of it, with the outside tests on, one lane and no app build (so no app to download)
  - **exit 5:** the run is still going or was cancelled: run the tool again
  - **exit 3 (034137):** the agent's item was sent back (`build-queue --command sent-back` says yes): the run is cancelled and the slot freed; nothing to rerun
  - **local runs** stop the same way, checked every 15 s, with exit 3
  - **`local` true:** the run on this Mac, in a build-queue slot, as before; `swift-test-outside` is always on this Mac
- **`make-app` with `release` true:** by default dispatches suite `release` on the release tag at `HEAD` (a `v*` tag already pushed), waits, downloads the app, and checks it
  - **checks:** `codesign --verify --deep --strict`, and `Authority=FXMacroscope` for a release
  - **result:** `tmp/FXMacroscope.app`; a running bundle is never replaced
  - **`local` true:** builds the release on this Mac, as before; debug builds and previews are always on this Mac
- **`make-app` with `run` RUN:** downloads a finished run's app the same way (a `check` run's debug app goes to `tmp/FXMacroscope-dev.app`)
- **`.microspace/reported-scripts/_github.py`:** fx-scopekit's copy with only `REPO` changed, until `ci-run` replaces both; `scripts/tests/test_github_mode.py` compares them and skips where fx-scopekit is absent
- **No `--runner` flag** (094501 asks for one): `ci.yml` runs `swift test` itself, so nothing would use it
- **`gh` calls:** limited to dispatching and reading `ci.yml` runs of this repo, with no y/N
