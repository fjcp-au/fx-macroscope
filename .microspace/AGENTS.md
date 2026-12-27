# Workspace-level instructions for AI agents


## Detailed documentation

- See `$/docs/`
- The backlog (what's open — bugs, decisions, hand checks, ideas, tooling) is no longer in this repo: since 5 Nov it is the suite-wide one in fx-agents-arch's `docs/product-backlog/`, where MACS's items are titled `[macs]`. Read it there, but never edit it: to add an item or change one (status, edits, closing as shipped), macromail `arch` a title and a description, and arch files it.
- Daily-use feedback goes into `$/docs/feedback-log.md` as it arrives. Keep it up to date.
- UI labels follow fx-agents-arch's `docs/ui-label-capitalization.md`: title style for what you act on or that names a place, sentence style for what describes or reports; identifiers as they are.

IMPORTANT: Always keep the docs in sync with the code.

When shipping, if `git status` shows purely documentation changes (notes, idea lists, doc fixes), then include them in the release commit without checking with the human first; never ask before folding them in, and never stash them aside.


## Naming: fx-macroscope (v1.7.0 rename)

The project was renamed from fx-macro-agent to fx-macroscope in v1.7.0. Historical documents may mention the old name; never reintroduce it in new code. Current names:

- Shorthand "MACS" is prose-only (docs, commit messages). Everywhere else spell it out: the Swift package, target, executable, and CLI are `fx-macroscope`; Swift types use `FXMacroscope…` (e.g. `FXMacroscopeApp`).
- The app bundle is `FXMacroscope.app` (matches the GUI display name; the human's call). Bundle ID and Keychain service use the human's domain: bundle ID `au.fjcp.fx-macroscope1` (the `1` is the major version, added in v1.18.9 to escape macOS's stale notification icon; v2 gets `…2`), Keychain service `au.fjcp.fx-macroscope.publish` and log subsystem `au.fjcp.fx-macroscope` (both deliberately unchanged); URL scheme `fx-macroscope://`.
- User data is XDG: `~/.config/fx-macroscope/`, `~/.cache/fx-macroscope/`, `~/.local/state/fx-macroscope/` (hosts.json lives in the state dir). Nothing in `~/Library/Application Support`.
- A macrospace is a folder holding `.macrospace/config.toml` (v1.29.0, restructuring 9); the old `.macrospace` JSON document and its old UTI are retired.
- The GitHub repo is `fjcp-au/fx-macroscope`. The checkout's path differs per machine; don't assume one --- but it sits directly in `fx-agents/`, beside every other repo of the suite (e.g. `../fx-microscope`, `../fx-isoscope`, `../fx-microprotocol`, `../fx-macromail`, `../fx-agents-arch`, `../fx-microharness`), since the group folders were removed on 2026-11-30.
- The iPhone app is NOT in this repo: since 27 Oct it is fx-isoscope (`FXIsoscope`, bundle ID `au.fjcp.fx-isoscope1`), a sibling repo. The packages both apps share (MacsRemoteAPI, MacsShared, MacroHarness, MicroProtocol, MamaProtocol) are not in this repo any more: they live in fx-scopekit (`../fx-scopekit`), which this app depends on by version (`exact:` in `Package.swift`); change them there, additively only. scopekit's own `scripts/typecheck-ios` typechecks them for iOS, and runs in its CI.
- Every machine has migrated from the old name; the one-off `scripts/migrate-to-fx-macroscope` was deleted in v1.19.1 (recover it from git history if an old machine ever turns up). The CLI shim is `macs` (installed by `scripts/install-cli`), not `maca`.


## The inside and outside test suites

The two suites are called **inside the sandbox** and **outside the sandbox** (short: inside and outside), as in every repo (fx-microskills' `docs/sandbox-split.md`). The human, 3 Dec: `swift-test` runs on the host with no prompt, so builds and regression runs go on overnight.

- **`swift-test`** (`item` and its `priority`; optional `filter` and `root`): a reported script; builds and runs the tests on the host, with no prompt, each run in the audit trail; by default the tests gated on `FX_MACROSCOPE_OUTSIDE_TESTS` skip. Every build and test run goes through it.
- **GitHub by default** (094501, 224501): `swift-test` runs `ci.yml`'s suite `check` on the pushed commit, and `make-app` with `release` true runs suite `release` on the release tag, each with no slot and no item; `local` true runs them on this Mac as below. `make-app` with `run` RUN downloads a run's app. Details in `docs/testing.md`.
- **A build slot (with `local` true, and for debug builds and previews):** `swift-test` and `make-app` claim one from the build queue for `item` (the 6-digit backlog id, or `none`) and free it at the end; a claim you hold by hand is left held. When the claim waits, they build nothing (exit 75): end your turn, and run again when mail says the slot is free. Run one build or test at a time: two at once share one claim, and the first to finish frees it. `docs/hard-won-knowledge.md` has the details.
- **The outside suite:** a test that can't run inside the sandbox (a real PTY or NSWindow, a TCP listener, an interactive zsh, ssh, the pasteboard) is gated on `FX_MACROSCOPE_OUTSIDE_TESTS == "1"` (`outsideTestsEnabled` in `MacsTestSupport`), and its suite's name starts `Outside` (`OutsideSessionWindowTests`). Only the unsafe script `swift-test-outside` runs it (same arguments as `swift-test`; call it with `unsandboxed: true`, so the human answers a y/N every run; `swift-test` has no `outside` argument and refuses `--outside` otherwise), and only at the regression run, or when arch names an outside suite. When nobody can answer, the outside half is parked.
- **Gate only what must be gated:** first make the test sandbox-friendly (a `ScratchDir` under `TMPDIR`, never `/tmp`; no TCP; no interactive shells); never gate a test to hide a failure. A list of what the sandbox refuses is in `docs/hard-won-knowledge.md`.


## Targeted tests per change and release; the regression run on arch's word

The human, 15 Nov: the full suite ran too often and loaded the laptop. No test is dropped; the suites are split by name. Every UI and window test lives in a suite whose name starts `Outside` (the ones gated on `FX_MACROSCOPE_OUTSIDE_TESTS`, and the off-screen window ones).

- **Targeted tests (every change and every release):** the tests of the new or changed code and of what it touches or interacts with (unit or UI, whichever cover it), by the `swift-test` tool's `filter` (the outside suites skipped), and nothing more; a touched outside suite waits for the regression run unless arch asks for it. (Since 16 Nov, not the whole unit suite instead; see "Fewer Swift builds" below.) Arch's "test and release" means this, then the release steps. A new UI or window test goes in an `Outside…Tests` suite, so it stays out of that unit run.
- **Regression run:** first `swift-test` with no filter (everything but the outside suite, about 10 s once built); then `swift-test-outside` (unsandboxed, the human's y/N) with no filter, for the outside suite (it reruns the rest too: two to two and a half minutes, measured 120–145 s). Twice a day (midday and end of day), only when arch sends "regression run"; its failures are fixed and released in that run.
- **Green only when both halves ran:** the inside half lists the outside suite as skipped, not passed. When the outside half can't run, the report says "outside half parked" and names it, so a green inside half is never taken for the whole run.
- **Not raw `swift test`:** use the tool, which has the flags and the scratch dir.

### Fewer Swift builds (the human, via arch, 16 Nov)

Builds are the expensive part on this laptop; a scopekit pin move once took nine build or test runs, mostly finding one renamed name at a time.

- **Pin moves:** before the first build, search the code (tests included) for every name the release notes rename or remove, and fix them all; then build
- **One build per round of fixes:** a test run is that build; no separate `build` or `build-for-testing` before it
- **Targeted tests by class:** run only the touched test classes (the `swift-test` `filter`), not the whole unit suite; the full suite is the end-of-day regression run, which needs the human's OK

## A big UI rework: show its first piece early (122002)

The human, 2026-12-09 19:02 and 20:17+08:00: build the visible part first, light builds only, show it to him, take his tweaks, then carry on.

- **The design** is arch's [110446](../../fx-agents-arch/docs/designs/2026-12-09-110446-ui-rework-preview-on-mac-design.md)

- **Which items:** a new screen, changed navigation, a layout reworked across screens; never a tweak
- **The first piece:** the visible part with made-up data, added to `PreviewScreens` (`Sources/fx-macroscope/App/PreviewApp.swift`), built in the item's worktree
- **Show it:** `make-app` with `preview` SCREEN (and `worktree`, the folder under `worktrees/`), item `none` (the build queue refuses the item itself before its code review passes)
  - it quits the open preview, builds the debug bundle, and opens it on that screen
  - the preview stays open on the human's Mac until he closes it or the next one replaces it (one at a time)
  - it is the debug bundle: no harness, no macrospace, nothing of the human's FXMacroscope, which is never touched
- **When the human has answered:** `make-app` with `preview-stop` true
- **Tell him:** mail the code stage's coordinator: the item, the screen, "open on your Mac now"
- **Nothing waits on it:** carry on with the rest; his tweaks come back as changes to the work in hand
- **Until the script change is installed** (new scripts install in a batch): send a screenshot instead
- **A build before review:** allowed for this preview only, with a slot claimed (the preview tool does)


## Compiling: read every warning, not just errors

After ANY build or test run, look at the compiler output for `warning:` lines — never grep for `error` alone. A warning is a finding: read it, and fix it before shipping (or, if it's environmental, say so and why). "Case is already handled by previous patterns" in a switch is a logic bug, not noise: the dead case's behaviour does not exist. Incremental builds may not re-emit warnings for unchanged files, so a changed file's clean silence is not evidence — check warnings in the build that FIRST compiled the change (a fresh scratch dir if unsure). The v1.22.11 spinner bug shipped because the build was grepped for errors only: the compiler flagged the dead spinner-reset case as a warning, and it went unread.


## Releasing: the version lives in `scripts/app-version`

Since v1.29.13 the version is not in `Support/Info.plist` (which the sandbox can't write): `scripts/make-app` stamps the bundle at build time with `scripts/stamp-version`.

- **Version bump:** edit `scripts/app-version` (one line, e.g. `1.29.14`); never edit the plist's version keys, which are overwritten
- **Build number:** automatic, HEAD's commit count; nothing to bump
- **Tag:** `v` plus the contents of `scripts/app-version`, on the release commit; a build from that clean, tagged commit reads exactly as the release, and any other build reads `<version>+dev.<hash>` in About
- **Order:** bump, docs and feedback log, tests, commit, tag, push; then build with the `make-app` tool (release; it runs `pgrep`, which the sandbox blocks, so building the bundle needs the host), then publish; the release stops there
- **Publish** (since 9 Nov, for the work laptop's `fx-agents-install`; fx-agents-arch's `docs/binary-distribution-design.md`): after the push and the release build, `scripts/release-assets` (sandboxed) makes `tmp/release/<version>/` with `FXMacroscope-<version>.zip` (refusing a `+dev` bundle) and `fx-macroscope-cli-<version>.tar.gz` (the tagged `macs`); then the `publish-release` tool with `version` and `assets: tmp/release/<version>` creates the GitHub release with it and `SHA256SUMS`. The app ships unregistered: no provisioning profile or entitlements
- **Never install** (the human, 2026-12-08 18:53): a macs engineer publishes a release and stops.
  - No `install-release`, no app install, no `install-binaries`.
  - Installing and switching over happen only when the human opens install and asks for the batch; arch/coord-release does the install.
  - `install-app` and `scripts/install-cli` stay for development builds only, never for a release.
- **Ship it:** test, commit, tag, push, publish (`publish-release`), then stop
- `scripts/stamp-version --print` shows the version and build a build would get
