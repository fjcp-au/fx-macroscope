# fx-macroscope module boundaries

Steps 0 to 3 are done (16 Nov; see the "Result of…" sections at the end); step 4 is still a proposal. The rest of this document is the proposal as made (fx-agents-arch backlog `20261115120432-code-split-f-module-boundaries`; background in arch's `docs/code-split-analysis-2026-11.md`, section F). It says where to cut the one executable target into library targets and the one test target into several, so that a request that touches one part builds and tests that part only.


## Today

- One package, one executable target `fx-macroscope` (`Sources/fx-macroscope/{App,Editor,Harness,Model,Terminal,Views}`), one test target `fx-macroscope-tests`.
- Any change to an `internal` declaration recompiles the whole test target, because every test file sits in one module that `@testable import`s the app.
- Narrowing a test run is by name: the `Outside…` prefix, and the `swift-test` tool's `filter`.
- The dependencies the code really has (counted from the type references between the directories, not the comments):
  - `Model` has none on `App`, `Terminal`, `Editor`, `Views` or `Harness`. Its ties outward are four files that are not really model: `ViewerSession`, `MacromailController`, `FileSessionLayout` and `WindowStarter`.
  - `Editor` is nearly self-contained. `EditorViews.swift` reaches into the app (`model.offersViewers`, `model.viewEditor`), and `EditorTextComponent.swift` calls `AppAppearance.resolved` once (line 550).
  - `Terminal` is two things: the shell terminal (`TerminalPane`, `FolderShells`, `TerminalLetterbox`, the shell-prompt and escape helpers), which stands alone; and the agent pane (`ProtocolPane`, `SessionPane`, `MicaChannel`), which couples to `Harness` and `AppModel`.
  - `Harness` depends on `Model`, `Terminal` (the channel protocols) and `MacroHarness` from scopekit, and `AppModel` depends on it.
  - `App` and `Views` sit on top of everything.


## The parts

Three library targets cut out of the executable, bottom up, in the same root `Package.swift`; the app stays an executable on top of them.

| Target          | What goes in                                                                                                                                                                                   | Depends on                         | About    |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- | -------- |
| `MacsModel`     | `Model/` minus the four files above: the value types, the stores, the config, the macrospace walk, the remote-host and SSH code, the conversation index. Foundation only, no AppKit or SwiftUI | scopekit libraries it already uses | 6–7k     |
| `MacsEditor`    | `Editor/` minus `EditorViews.swift`; an appearance seam in place of the one `AppAppearance.resolved` call                                                                                      | `MacsModel`, STTextView, Neon      | 2.9k     |
| `MacsTerminal`  | the folder shells: `ShellTerminalView`, `TerminalLetterbox`, `FolderShells`, the escape, prompt, OSC and reaper helpers; the `SessionPane` protocol                                            | `MacsModel`, SwiftTerm             | 2.2k     |
| `fx-macroscope` | `App/`, `Views/`, `Harness/` (all of it), `ProtocolPane`, `MicaChannel`, `PaneFactory`, `ViewerSession`, `EditorViews.swift`, `MacromailController`, `FileSessionLayout`, `WindowStarter`      | all three, scopekit                | the rest |

- **Stays in the app:**
  - Everything that knows `AppModel`: the views, the window and menu code, the focus and sharing code.
  - `Harness/` as a whole, for now (see code split D below).
  - `ProtocolPane`, `MicaChannel` and the adapters that bridge the harness to them (`HarnessMicaChannel`, `HarnessMover`).
  - `ViewerSession`, `MacromailController`, `FileSessionLayout`, `WindowStarter`: each holds an `AppModel`-side concern or imports AppKit, and moving it would drag the app in.
- **How the cut is made:**
  - Extra library targets in the same package, not separate local packages: no new `Package.swift` or `Package.resolved`, no clash with the old `Packages/` name, one version pin set.
  - Cross-module API is `package`, not `public`: the targets are one package, so nothing leaks to a client, and `@testable import` still works in debug.
  - Name the targets `Macs…` as the scopekit ones are (`MacsRemoteAPI`, `MacsShared`), so a stray `import` reads clearly.
- **The one seam in each cut:**
  - `MacsEditor`: `AppAppearance.resolved(_:)` becomes an injected `(NSColor) -> NSColor` (a static the app sets at launch; the editor's default is the identity). `AppAppearance` itself (28 lines) stays in the app.
  - `MacsTerminal`: `SessionPane.harnessHandle` names a `HarnessSessionHandle`, which lives in scopekit's `MacroHarness`, not in the app, so `MacsTerminal` can depend on `MacroHarness` for that one type; if that proves too heavy, replace it with a small `ShownSession` protocol that `HarnessSessionHandle` conforms to in the app. Prefer the first; it is no code at all.
  - `MacsModel`: nothing, once the four files are out. `ViewerSession` and `MacromailController` move first inside the target, as a rename, which checks the claim before any target exists.


## Test targets

| Test target           | What goes in                                                                                                                                                                                                                                                              | Needs                        |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------- |
| `MacsModelTests`      | the pure suites: `MacroSpaceConfigTests`, `ConversationIndexTests`, `MicroSpaceStoreTests`, `HostStoreTests`, `HostsFileTests`, `OutsideSSHTests`, `Remote…Tests`, `SCPBridgeTests`, `SessionStatusTests`, `MacroSpaceTreeTests`, `AnonymousMacroSpaceTests` and the like | `MacsModel`                  |
| `MacsEditorTests`     | `Editor*Tests` (about 2.6k lines), `OutsideEditorFillTests`, `OutsideEditorSnapshotTests`                                                                                                                                                                                 | `MacsEditor`, test support   |
| `MacsTerminalTests`   | `LaunchCommandTests`, `ShellEscape*`, `ShellMarginViewTests`, `TerminalLinkTests`, `OSC777Tests`, `ChildReaperTests`, the `Outside…Tests` of the folder terminals                                                                                                         | `MacsTerminal`, test support |
| `MacsTestSupport`     | not a test target: the shared helpers `OutsideWindowGate`, `QuietWindow`, `TestMacrospace`, `PromptFixture` (`FakeSessionPane` is in `fx-macroscope-tests`)                                                                                                               | the libraries                |
| `fx-macroscope-tests` | what is left: the harness tests, `AppModel` and window tests, view tests, the host windows                                                                                                                                                                                | everything                   |

- The outside gating stays as it is (`FX_MACROSCOPE_OUTSIDE_TESTS`, `…E2E`, `…FRONT_TESTS`), and the `Outside…` prefix stays (the `…HostTests` suffix until 26 Nov), so the `swift-test` tool's filter and arch's "regression run" mean the same as today.
- A SwiftPM `--filter` can then name a target (`MacsEditorTests`) as well as a suite, so "the Editor's tests" is a module and not a regex that has to be kept right.


## Test time

Measured on a debug build, idle laptop, 16 Nov, on the smallest targets that answer each question; no full suite was run for this.

| What                                                                  | Measured                                                              |
| --------------------------------------------------------------------- | --------------------------------------------------------------------- |
| Editor inside suites                                                  | 129 tests, 11 suites: 0.39 s of tests, 10 s wall with the build check |
| Editor outside suites                                                 | 9 tests, 2 suites: 8.65 s                                             |
| Terminal-related suites                                               | 57 tests, 12 suites: 5.57 s                                           |
| Pure-model suites                                                     | about 2 s of tests                                                    |
| Incremental build, a body-only change                                 | about 10 s wall                                                       |
| Incremental build, an `internal` declaration added in Editor or Model | about 25–28 s wall (the whole test target recompiles)                 |
| Release build                                                         | about 102 s                                                           |
| Full suite (arch's step 0)                                            | about 2½ minutes; the outside suites run up to about 90 s in parallel |

What a request would run, before and after:

| A request touching    | Today                                                             | After the split                                                                                                                |
| --------------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Editor only           | filter on the editor suites; a 25–28 s rebuild of every test file | `MacsEditorTests`: rebuilds `MacsEditor` and its tests only; about 8–12 s (estimate), plus 9 s if the outside suites are in it |
| Model only            | the same 25–28 s rebuild; the pure suites take about 2 s          | `MacsModelTests` first (a few seconds of build, estimate), then the dependants' builds only when a `package` signature changed |
| Terminal only         | the same rebuild; 5.6 s of tests                                  | `MacsTerminalTests`: about 8–12 s build (estimate) plus 5.6 s                                                                  |
| Harness, App or Views | the same rebuild; the harness and view suites                     | no change: they stay in the app target, but the rebuild no longer carries the three libraries' tests                           |

- **What the split saves, honestly:** a test filter already gives most of the saving in test run time, since the suites are quick (the Editor's 129 tests take 0.39 s). The gains are:
  - **Build time:** an interface change in one part no longer recompiles every test file; an estimated 8–12 s build for a change in one module, against about 25–28 s today, and body-only changes in a library skip the dependants' tests.
  - **A module, not a regex:** "run the Editor's tests" is `swift test --filter MacsEditorTests`, not a pattern that has to name every suite, and a new editor suite is in it by where its file sits.
  - **A dependency direction the compiler enforces:** `MacsModel` cannot import AppKit views, the editor cannot reach `AppModel`; today only the habit of the code keeps that true.
- **What it does not save:** the full regression run. The host-window suites stay the cost they are (up to about 90 s in parallel); splitting where they live does not make them quicker. The release build gets slightly slower or the same, as there are more modules to link, and whole-module optimisation then works per target.
- **Over today's full suite:** a request in one part would run its target (about 10–20 s with the build, estimate, 25 s for an outside suite included) in place of the about two and a half minutes of the full suite, but a filtered run already gets most of that; the targets make the narrow run the default and quick to build.


## What moves to scopekit (code split D)

Code split D moves the shared harness-client code into scopekit's `MacroHarness` (now about 2.6k lines: `HarnessClient`, `Wire`, `Summary`, `ConversationList`, `FolderList` and others). Macs's `Harness/WindowHarness.swift` (1089 lines) is the main thing that thins: its non-UI session-list, conversation-list and request-and-reply handling goes to scopekit, leaving the part that knows `AppModel`.

- **What it takes out of macs:** most of `WindowHarness`, and with it most of the code the harness tests (`WindowHarnessTests`, `HarnessSharingTests`, `HarnessMoverTests`) exercise: those tests move with it, to scopekit's `MacroHarnessTests`, and macs keeps a thin set over its own adapters.
- **What stays:** the adapters that bridge a harness session to Terminal's `MicaChannel` protocol (`HarnessMicaChannel`, `HarnessMover`), and the sharing, focus and make-microspace glue that touches `AppModel`.
- **So the boundaries do not fight it:**
  - **`Harness/` is not made a target** until D has landed: packaging 1089 lines about to be halved would move code twice, and a `MacsHarness` target would be left holding only the adapters.
  - **`MacsTerminal` depends on `MacroHarness` only for the `harnessHandle` type**, not for `WindowHarness`; D changes neither.
  - **After D**, if the adapters are still sizeable, they could become a `MacsHarnessAdapters` target; it is a fourth cut, decided then, not now.
  - **Scopekit's contract is additive only**, so D grows `MacroHarness` and macs bumps its pin; the cuts here are in macs's own package and are independent of the pin.


## Coming work it shouldn't block

- **Code split C (conversation reads to maha's `conversations` request):** `Model/Conversations.swift` (250 lines) shrinks to the parts that do not read the folder, or goes. It is in `MacsModel`, so the change is within one target and its tests (`ConversationIndexTests` in `MacsModelTests`); nothing outside depends on how it reads, only on its types, which stay. Doing C first or after the split costs the same.
- **Waking a particular conversation for mail:** that is a harness request and the mail pane's handling of it: `MacromailController`, `MailAlerts` and the harness adapters, all of which stay in the app (`MailAlerts`, 97 lines, is a pure model type and could join `MacsModel`; left in the app while this is open). The boundaries put no new target between the mail model and the harness, so the work stays in one place.
- **Code split E (shared SwiftUI views stay in scopekit, UX changes batched into its releases):** no effect; `Views/` stays in the app, and the editor, terminal and model targets contain no SwiftUI that scopekit also draws.


## Order and risk

In this order, each a release of its own with the targeted tests only:

| Step | Move                                                                                                                                                                  | Risk                                                                                                                                                                                                                                                                                        |
| ---- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0    | Inside the app target: move `ViewerSession`, `MacromailController`, `FileSessionLayout` and `WindowStarter` out of `Model/`, and `EditorViews.swift` out of `Editor/` | Low. A rename of folders, and the proof that the cuts are real before any target is made.                                                                                                                                                                                                   |
| 1    | `MacsEditor` and `MacsEditorTests`, with the appearance seam and `MacsTestSupport`                                                                                    | Low to medium. The editor is self-contained; the risk is in `MacsTestSupport` (the helpers are used by Terminal and app tests too, so they go first), and in the STTextView and Neon pins staying in one place.                                                                             |
| 2    | `MacsModel` and `MacsModelTests`                                                                                                                                      | Medium. The biggest by use: `App` and `Views` use the Model API everywhere, so every type they touch needs `package` (or `public` and an explicit `init`: a `package` struct has no memberwise `init` visible to another module). Mechanical, a lot of lines, and one build error per miss. |
| 3    | `MacsTerminal` and `MacsTerminalTests`                                                                                                                                | Medium to high. The `SessionPane` and `harnessHandle` cycle between Terminal and Harness; `TerminalPane`'s ties to `AppModel`'s event routing (`TerminalEvent`); SwiftTerm stays pinned exact, and only this target imports it.                                                             |
| 4    | After D: decide on the adapters                                                                                                                                       | Low, and optional.                                                                                                                                                                                                                                                                          |

- **Risks across all of them:**
  - **A `package` annotation per cross-module type:** cheap to add and the compiler lists each miss, but a large diff, so release it alone, not with a feature.
  - **Hidden global state:** statics and singletons (`AppAppearance`, the defaults keys, `ChildReaper`) must stay in the target that owns them; two copies of one in two modules is silent. Check each by grep before the move.
  - **The Editor's outside tests rewrite the tracked screenshots** under `docs/screenshots/editor/` (7 or 8 files each run); moving the tests must keep their paths, or the restore step each run needs gets harder to remember.
  - **`@testable import` across modules:** it works in a debug build, which is the only build the tests use; a release build is never tested, so `package` access is enough.
  - **Step 1 is also the check of the whole idea:** if the editor's cut shows no build-time saving (measure the 25–28 s case again), stop there and do not do 2 and 3.


## Result of steps 0 and 1

Done 16 Nov, at arch's go (`20261116014250-arch-macs`), each its own commit, with the targeted tests only.

- **Step 0:** `ViewerSession`, `MacromailController`, `FileSessionLayout` and `WindowStarter` moved from `Model/` to `App/`, and `EditorViews.swift` from `Editor/` to `Views/`. No new target.

- **Step 1:**
  - **`MacsEditor`** (`Sources/MacsEditor/`): the editor's files, depending on STTextView, STTextView-Plugin-Neon, MicroProtocol and (from 1.148.0) scopekit's `EditorCore`, which now holds the editor's pure parts. Everything the app or the tests use across the boundary is `package`, with an explicit `package init` where a memberwise one was used.
  - **The appearance seam:** `EditorAppearance.resolve`, a `(NSColor) -> NSColor` closure that defaults to the identity. `EditorTextBuilder.theme` is a computed property, so it reads the closure on each use, whatever the set-up order. `AppDelegate.applicationWillFinishLaunching` sets it to `AppAppearance.resolved`; `AppAppearanceTests` sets it too.
  - **`MacsTestSupport`** (`Tests/MacsTestSupport/`): `OutsideWindowGate` (the `.outsideWindows` trait), `QuietWindow`, and the gates `outsideTestsEnabled`, `needsFrontWindow`, `needsUnlockedScreen` and the `.pasteboard` trait. The env gates (`FX_MACROSCOPE_OUTSIDE_TESTS`, `…FRONT_TESTS`, `…E2E`) and the outside suite names are unchanged (named `…HostTests` then). `WindowManager.makeQuiet()` stays in the app's tests, as it needs an app type.
  - **`MacsEditorTests`** (`Tests/MacsEditorTests/`): the editor's suites. Three suites that needed app types were split, and their app-side halves stay in `fx-macroscope-tests`: `EditorMenuTests` and `EditorPlaceLinksTests` (`EditorMergeChoicesTests` moved to scopekit with the type, 1.148.0). App tests that reach editor internals use `@testable import MacsEditor` (debug builds only, which is the only build the tests use).
  - **Screenshots:** the outside tests keep their paths under `docs/screenshots/editor/`.

- **Build times** (debug, `swift build --build-tests`, 16 Nov, the 1-minute load average low; wall seconds for the same two probes, before and after):

  | Change in `EditorVisuals.swift` | Before (Editor in the app target) | After (`MacsEditor`)             | Saved                            |
  | ------------------------------- | --------------------------------- | -------------------------------- | -------------------------------- |
  | A body-only change              | 6.8 s (builds 5.7 s)              | 5.0 s (builds 3.9 s)             | about 1.8 s of wall (about 26 %) |
  | An `internal` declaration added | 21.4–22.0 s (builds 20.3–20.9 s)  | 16.9–17.5 s (builds 15.8–16.4 s) | about 4.5 s of wall (about 21 %) |

  - **The saving is real but smaller than the proposal's estimate** (8–12 s against 25–28 s): measured again the same way, the before figure for an `internal` change is about 21 s, and it is about 17 s after.
  - **An `internal` change still costs about 17 s:** the app's test target imports `MacsEditor` with `@testable`, which sees `internal` declarations, so it still recompiles when one changes; a body-only change skips that. This is not diagnosed further.
  - **Verdict:** step 1 saves build time, so it stays. The saving grows with the size of what the Editor's dependants would otherwise recompile, so steps 2 and 3 should save more, where the targets are bigger.


## Result of step 2

Done 16 Nov, at arch's go (`20261116020104-arch-macs`), with the targeted tests only.

- **`MacsModel`** (`Sources/MacsModel/`): the former `Model/`, Foundation only, depending on MacsSharedCore and MicroProtocol. Everything the app or the tests use across the boundary is `package`, with an explicit `package init` for each struct that used its memberwise one, and `package` on the members of the extensions that declare conformances. Most app and test files gained `import MacsModel`.
- **A fifth file stayed in the app:** `EditorFocus` needs `ViewerSession`, so it moved from `Model/` to `App/` along with the four of step 0.
- **One SwiftUI-only call replaced:** `Array.move(fromOffsets:toOffset:)` (SwiftUI) became `Array.moveElement(at:toOffset:)` in `MicroSpaceStore.swift`, with the same result.
- **`MacsModelTests`** (`Tests/MacsModelTests/`): `ConversationIndexTests`, `EditorContextSettingTests`, `MacroSpaceConfigTests`, `MacroSpaceFolderTests`, `MicroSpaceStoreTests`, `MicroSpaceValidatorTests`, `PastedImageTests`, `SCPBridgeTests`, `SessionStatusTests` and `OutsideSSHTests`, each with `@testable import MacsModel`. `WorkdirTests` and `RemoteHistoryTests` stay in the app's tests, as they need app types. `ScratchDir`, which many suites share, moved to `MacsTestSupport`.
- **The spread of `package` and the `init`s was what this document expected** (mechanical, a lot of lines, one build error per miss), so there was no stop.

- **Build times** (debug, `swift build --build-tests`, 16 Nov, the 1-minute load average under 10 at the start of each run; wall seconds, the same two probes in `MailAlerts.swift`, before and after):

  | Change in `MailAlerts.swift`    | Before (Model in the app target) | After (`MacsModel`) | Saved |
  | ------------------------------- | -------------------------------- | ------------------- | ----- |
  | A body-only change              | 6.5–6.6 s                        | 5.4–7.0 s           | none  |
  | An `internal` declaration added | 22.9–23.9 s                      | 29.3–37.3 s         | none  |

  - **No saving from step 2:** a body-only change was fast before and still is, and an `internal` change costs as much as before or a little more.
  - **Why, as far as measured:** the app is still one large target that depends on `MacsModel`, and in a debug build (the only build the tests use) the module interface carries the `internal` declarations too, so a new one still rebuilds the dependants, which are now the whole app and its tests. The `@testable` recompile did not stop with the model's tests moved out. Not dug into further, as asked.
  - **Reading:** the cut costs nothing in build time and gives the boundary, the Foundation-only guarantee and a test target for the pure model; a saving, if any, would have to come from cutting the app itself (an untested guess).


## Result of step 3

Done 16 Nov, at arch's go (`20261116034058-arch-macs`), with the targeted tests only.

- **`MacsTerminal`** (`Sources/MacsTerminal/`): the former `Terminal/` but for `ProtocolPane`, which stays in the app (it drives `MicaSession` and the natively drawn transcript, which are the app's). Depends on MacsModel, SwiftTerm, MacsSharedCore, MicroProtocol, MacroHarness, ShellMarks and ShellMarksSwiftTerm. Everything the app or the tests use across the boundary is `package`, with an explicit `package init` where a memberwise one was used.
- **The `harnessHandle` seam:** `harnessHandle` is `AnyObject?` in `SessionPane`, and the app reads it through `SessionPane.harness` (`AppModel+Focus.swift`), which casts to `HarnessSessionHandle`.
  - **The document's reading was wrong on one point:** `HarnessSessionHandle` is the app's own class (`Harness/WindowHarness.swift`), not scopekit's, so `MacsTerminal` could not name it. Moving it into the target would have dragged the harness window code in; an opaque handle with one cast on the app side costs one line.
  - **`TerminalPane` hands out its `TerminalChannel`** (which the app's `HarnessTerminal` is), so the cast succeeds for it; `ProtocolPane` hands out its `MicaChannel`; a fake returns what a test sets.
- **`SessionPane` became a protocol (it was a class):** a `package` class cannot be subclassed or have members overridden from another module (`package` and `open` cannot be combined, and an `open` member cannot use a `package` type), and `ProtocolPane` and the test fake override it. The protocol has the stored state each conformer declares for itself, and a `package extension` with the defaults the base class had (no harness handle, no mirror, and so on). `SessionPaneMirror`, `HostedPaneMirror`, `SessionEvent` and `SessionPaneFactory` are unchanged. Call sites needed no change.
- **`MacsTerminalTests`** (`Tests/MacsTerminalTests/`): `TerminalPaneTests` (launch command and throttle), `ShellMarginViewTests`, `TerminalLinkTests`, `ChildReaperTests` and `OutsideSwiftTermPaneTests.swift`, each with `@testable import MacsTerminal`.
  - **Stayed in `fx-macroscope-tests`, as they need app types** (`AppModel`, `ProtocolPane`, the fakes, `CannedRunner` and `LoopbackRunner` from `SSHTests`): `OSC777Tests`, `OutsideFolderTerminalTests`, `OutsideShellPauseTests`, `ShellEscapePaneTests`, `RemoteCwdShimTests` and the new `ShellPromptStateTests` (split from it), and `FakePaneContractTests` (split from `TerminalPaneTests`). Each imports `MacsTerminal` and, where it needs a member only `internal`, `@testable`.
  - **Nothing was promoted to `package` just for tests.**
- **Since 163131** (the old terminal renderer removed): `TerminalPane`, `TerminalChannel` and `HarnessTerminal` are gone, with `OutsideSwiftTermPaneTests`, `OutsideShellPauseTests` and `ShellPromptStateTests`; `TerminalPaneTests` is now `LaunchCommandTests`, and `FakeTerminalPane.swift` is `FakeSessionPane.swift`.
- **A SwiftTerm note:** the app still imports SwiftTerm for its own views, so "only this target imports it" (the table above) is not so; it stays pinned in one place, `Package.swift`.

- **Build times** (debug, `swift build --build-tests`, 16 Nov; wall seconds, the same two probes in `TerminalSupport.swift` (`ActivityThrottle`), before and after; the 1-minute load average was about 2 before and about 5 after, so if anything the after figures are pessimistic):

  | Change in `TerminalSupport.swift` | Before (Terminal in the app target) | After (`MacsTerminal`)    | Saved                            |
  | --------------------------------- | ----------------------------------- | ------------------------- | -------------------------------- |
  | A body-only change                | 8 s (builds 6.9 s)                  | 4–5 s (builds 3.6 s)      | about 3–4 s of wall (about 45 %) |
  | An `internal` declaration added   | 16–17 s (builds 14.9–15.7 s)        | 14 s (builds 12.1–13.5 s) | about 2–3 s of wall (about 15 %) |
  | Nothing changed (warm)            | 10 s                                | 5 s (builds 2.1 s)        | about 5 s of wall                |

  - **A saving, as step 1's, not step 2's:** the body-only case roughly halves, and the `internal` case is a little faster. The same reason as step 1 holds for the rest: the app's tests import `MacsTerminal` with `@testable`, so an `internal` change still recompiles them.
  - **Verdict:** the step stays, for its boundary and for the saving.

- **Pre-existing, not from this step:** `SessionWindowTerminalTests` fails the same eleven expectations on the commit before this step (checked by stashing this step's work and running it alone; the cause is not looked into); `HarnessFocusTests` failed in the first run here because the test fake's `harnessHandle` had the old type and no longer witnessed the protocol, and was fixed in the fake. Build warnings: only the existing `ToolArgsFormatTests` main-actor ones.


## What this asks of arch

- **A go on step 0 and 1:** they prove the claim for little cost and are independent of C and D.
- **Whether D lands before step 3**, as the `harnessHandle` seam is easier to choose once the shape of `MacroHarness`'s public types is settled. **Answered (16 Nov):** D's pieces 6b and 7 are adopted (fx-scopekit 3.9.0: typed calls and `HarnessSessionRegistry`), so step 3 is unblocked: the session list, summaries and handovers are scopekit's, and what macs keeps per session (handles, windows, terminals, viewers) sits on top in `WindowHarness`.
