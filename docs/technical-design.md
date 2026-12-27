# fx-macroscope (MACS) technical design

How MACS is built, kept in step with the code: each release updates the entries it changes, and an entry marked history describes code since removed. Session-established facts about the sandbox and toolchain live in `hard-won-knowledge.md`. This is the overview: the stack, the naming and the build here; each feature's code is in its own design below, beside what the feature does. The functional design is [functional-design.md](functional-design.md).

**The words (19 Nov, phase 1 of the agent idea):** the app's labels, menus, help and alerts say agent (active or inactive), transcript and view where this document says session, conversation and pane (see "The words" in `functional-design.md`). The code is unchanged: type and member names (`Session`, `newAgentSession`, `stopSession`, `askDeleteConversation`), the wire's fields and kinds, `.microspace/convos/` and the `/convo` and `/new-convo` commands keep their names, and this document uses them as the code does.


## Stack and key decisions

- **Always dark** (v1.99.0; fx-agents-arch backlog `20261113035620`): `App/AppAppearance.swift`. `AppDelegate.applicationWillFinishLaunching` sets `NSApp.appearance` to `.darkAqua` before any window, so AppKit and SwiftUI resolve every system colour, material and control dark, and nothing draws a light variant. `AppAppearance.resolved(_:)` fixes a dynamic colour to its dark value; the editor's Neon theme (`EditorTextBuilder.theme`) is built from it, so the plugin's catalogue colours can't pick their light variants. No code branches on the appearance. MacsShared's `ViewerWebView` still dresses its web view `.aqua` on purpose: a page drawn for white. Tests: `AppAppearanceTests`, `OutsideAppAppearanceTests`; the screenshots are drawn dark.
- Swift, AppKit for the app shell (entry point, menu bar, windows) and SwiftUI for each window's content (v1.20.0: no SwiftUI `App`/`WindowGroup` at all), macOS 27+ (since 5 Dec 2026, macs-9; was 15+), swift-tools 6.4, built entirely with Swift Package Manager — no Xcode project. Development happens in VS Code via the official Swift extension (its `swift` debug type, backed by `lldb-dap` from the Xcode toolchain).
- SwiftTerm supplies the terminal view, PTY handling, and terminal emulation, pinned to an exact version via SPM so its SwiftTerm 2 API flux cannot move our build.
- SwiftTerm stays inside `MacsTerminal`: the folder shells (`ShellTerminalView`, `FolderShells`) and their helpers.
- Every session pane is a transcript (`ProtocolPane`, behind the `SessionPane` protocol). It reports app-level `SessionEvent`s that `AppModel` routes into the store.
- The old terminal renderer (`TerminalPane`, the `.shell` session kind, `HarnessTerminal`) was removed in 163131.
- libghostty adoption is deliberately deferred. When we take it on, libghostty will be vendored with the source pinned, taking its API flux out of our build; the folder shells' view is what it would replace.


## Layout

- **Module boundaries** (16 Nov; `module-boundaries.md`): steps 0 to 3 are done. Step 0 moved `ViewerSession`, `MacromailController`, `FileSessionLayout` and `WindowStarter` from `Model/` to `App/`. Step 1 made `MacsEditor` (`Sources/MacsEditor/`, the editor's files; cross-module API is `package`, never `public`), `MacsTestSupport` (`Tests/MacsTestSupport/`: the host gates, `QuietWindow` and the `.outsideWindows` and `.pasteboard` traits) and `MacsEditorTests` (`Tests/MacsEditorTests/`, the editor's suites). The editor reads its colours through `EditorAppearance.resolve`, a closure the app sets to `AppAppearance.resolved` in `AppDelegate.applicationWillFinishLaunching`; app tests that reach editor internals use `@testable import MacsEditor`. Step 2 made `MacsModel` (`Sources/MacsModel/`: the former `Model/` minus the files that need app types, which are `ViewerSession`, `MacromailController`, `FileSessionLayout`, `WindowStarter` and `EditorFocus`, now in `App/`; Foundation only; cross-module API is `package`, with explicit `package init`s) and `MacsModelTests` (`Tests/MacsModelTests/`, the pure-model suites; `ScratchDir` moved to `MacsTestSupport`); app files `import MacsModel`. Step 3 made `MacsTerminal` (`Sources/MacsTerminal/`: the former `Terminal/` but for `ProtocolPane`, which stays in the app; cross-module API is `package`) and `MacsTerminalTests` (`Tests/MacsTerminalTests/`: the pane, margin, link, reaper and SwiftTerm suites; the suites that need `AppModel`, `ProtocolPane` or the fakes stay in `fx-macroscope-tests`). `SessionPane` is a protocol, not a class, because a `package` class cannot be subclassed from another module; its `harnessHandle` is `AnyObject?` (the harness handle is the app's own class), which the app reads through `SessionPane.harness` in `AppModel+Focus.swift`.

- **Where the code lives:** the targets, files, scripts and tests are in [code-layout](designs/code-layout.md).


## Naming

"MACS" is prose-only shorthand. In code, configuration, directory names, file names and bundle IDs, the name is spelled `fx-macroscope`; where hyphens aren't legal it becomes `FXMacroscope…` (Swift types) or `fx_macroscope` (the module name SwiftPM derives from the target). The *display name* in the GUI — the app menu, Dock, window title, quit prompt, notification titles — is "FXMacroscope" (mixed case, both initials capital), set via `CFBundleName`/`CFBundleDisplayName` in `Support/Info.plist` and user-facing strings. Since v1.0.0 the bundle itself is `FXMacroscope.app` too, because Finder and the Dock label an app by its bundle's file name, not `CFBundleDisplayName`; the bundle ID and the executable inside stay `fx-macroscope` (changing the bundle ID would reset notification permissions).


## Notes

- The iPhone app (FXIsoscope) left this repo on 27 Oct for its own, fx-isoscope, checked out beside this one; its layout, build and tests are in that repo's `docs/technical-design.md`. It lived in `iOS/` here from v1.14.0 to v1.24.x (see git history).
- **Quiet tests (14 Nov, the human):** a test run shows no window and never takes focus.
  - **One factory:** every outside test window is a `QuietWindow` (`Tests/.../QuietWindow.swift`, made by `quietWindow(size:styleMask:)`): parked at (-30000, -30000), its frame never pulled back on screen (`constrainFrameRect`), and `orderFront`, `makeKeyAndOrderFront`, `order(_:relativeTo:)` and `center` park it again. Ordered in off-screen it still lays out, snapshots, becomes key and takes first responder, so no test calls `NSApp.activate(ignoringOtherApps:)`.
  - **The app's own windows:** `WindowManager` has two seams, `windowMaker` (the `NSWindow` a spawned window is) and `activateApp` (what comes to the front). A test calls `manager.makeQuiet()` after `installRealSpawn()`: the windows become `QuietWindow`s and activation does nothing. Only `presentWindowlessAlert` still activates.
  - **The exception:** a synthesised trackpad scroll is not acted on in an off-screen window, so the scroll-gesture tests in `TranscriptFollowHostTests` carry `needsFrontWindow` and run only with `FX_MACROSCOPE_FRONT_TESTS=1` (windows then stay where they are made), at release, on the host with the screen unlocked.
  - **The rule:** a new outside test makes its windows with `quietWindow` (or `makeQuiet()`) and never activates the app. `QuietWindowTests` checks that a window is on no screen and that the manager doesn't activate.


## Feature designs

- **[The log lines](log-lines.md):** what the periodic `main thread`, `list passes`, `nav-traffic` and `memory` lines mean, and the signposts (175721)
- **[The navigation column](designs/navigation-column.md):** the tree of folders and agents down the left of every window: its rows, levels, tabs, selection and keys.
- **[The navigation column's levels and tabs](designs/navigation-levels.md):** how the column shows the macrospace's folders and agents level by level: its tabs and views, sessions in subdirectories, agent homes, and greyed-out rows.
- **[Windows and menus](designs/windows-and-menus.md):** the window itself: its colour, title, Open Panel in New Window, the menus and the Dock menu, and what the Mac remembers.
- **[Several windows on one macrospace](designs/several-windows.md):** File › New Window, what each window keeps, and when the sessions end.
- **[Macrospaces and microspaces](designs/macrospaces.md):** opening and making macrospaces, microspaces and scratch microspaces, from the File menu, Finder and the `macs` command.
- **[Sessions through the macro harness](designs/harness.md):** how every local agent, shell and mail mover runs through fx-macroharness, and how the window is shared with the phone.
- **[An agent's life cycle](designs/session-lifecycle.md):** starting, resuming, pausing, sleeping, restarting, stopping and deleting agents, and quitting the app.
- **[The transcript](designs/transcript.md):** how an agent's conversation is drawn and read: the static transcript, following, places, copying, As Text and replays.
- **[The transcript's performance](designs/transcript-performance.md):** how the transcript was made cheap to draw: spinners, layout, the CPU yardstick and the history of the list views.
- **[The composer](designs/composer.md):** where messages are written: the field, its buttons, history, the queue, `$` lines, pasted images and the notes rows.
- **The content tree (050702):** the model of where each column sits: `ContentTree` (splits and tabbed leaves), `ContentOwner`, `DefaultTrees`; see [windows and menus](designs/windows-and-menus.md). The window slots remain only as the internal store of live shells and viewers, until the follow-up item removes them.
- **[An agent's panels and layouts](designs/agent-panels.md):** the tab view and column view, the side slots, per-item layouts, back and forward, and the shells beside an agent.
- **[Viewers and editors](designs/viewers-and-editors.md):** a microspace's files shown read-only in viewers, or edited in editors, in the content columns.
- **[File agents](designs/file-agents.md):** agents tied to one file, beside its viewer or editor, and turning a folder agent into a file agent.
- **[The folder terminal](designs/folder-terminal.md):** an agent's folder has terminals of its own, where its agent's commands and the human's `$` and `$$` lines run.
- **[Notifications and approvals](designs/notifications-and-approvals.md):** notifications on the Mac and the phone, attention, approvals and their choices, and mail alerts.
- **[What a clicked link may do](designs/link-policy.md):** the one policy for every link click: what opens, what is shown in Finder, and what beeps.
- **[Macromail](designs/macromail.md):** mail between the macrospace's agents as MACS shows it: the Mailer row, recipients and the mail mover.
- **[Usage limits and the Claude account](designs/usage-and-account.md):** the usage gauge, the prompt cache's countdown and the account in the info line.
- **[The audit trail](designs/audit-trail.md):** the harness's tamper-evident audit log, as MACS shows it.
- **[MCP servers](designs/mcp-servers.md):** the agents' OAuth sign-ins to MCP servers: the MCP row, its pane, the banners and the sheet.
- **[Logging](designs/logging.md):** the log file, choosing its level (`--log-level`, `FX_LOG_LEVEL`, `[macroscope] log-level`), and what is logged at info.
- **[Code layout](designs/code-layout.md):** where the code lives: the package, its targets and files, the scripts, the tests and the dependency pins.
- **[Remote macrospaces](remote-macrospace-design.md):** retired (30 Nov 2026); the code is on the branch `archive/remote-macrospaces`
- **[Re-pairing agents](agent-target-repairing-design.md):** file and folder agents that survive their target moving
- **[Module boundaries](module-boundaries.md):** the package's targets and what each may depend on


## Sandbox notes (MICA `config.toml`)

Unattended sandboxed builds need two allow rules in MICA's microspace `config.toml`, covering the Darwin per-user directories Apple's toolchain writes to and that cannot be redirected (they are `confstr()` values, not environment variables). The rules use MICA's `${DARWIN_USER_TEMP_DIR}` / `${DARWIN_USER_CACHE_DIR}` interpolation, which resolves from MICA's launch environment:

- temp: `/var/folders/x6/9n5zyk9d4xsgqx1rmz3sg9jw0000gn/T/`
- cache: `/var/folders/x6/9n5zyk9d4xsgqx1rmz3sg9jw0000gn/C/`

Because the interpolation happens at MICA launch time, those two variables must be set in whatever environment MICA is started from — hence the exports in the human's `~/.zshrc` (`DARWIN_USER_TEMP_DIR` / `DARWIN_USER_CACHE_DIR`, populated via `/usr/bin/getconf`). If MICA is ever launched from a non-shell context (Finder, Raycast), the values must be provided another way or the rules will not resolve. Regenerate the values any time with:

```zsh
print -r "T=$(getconf DARWIN_USER_TEMP_DIR)" "C=$(getconf DARWIN_USER_CACHE_DIR)"
```

If builds start failing with `Operation not permitted` against a `/var/folders/<different-hash>/…` path, macOS rotated the per-user hash (typically after an OS update): regenerate the values and update the two rules in `config.toml`.

One more Apple quirk: SwiftPM wraps `Package.swift` manifest compilation in its own nested `sandbox-exec`, and macOS forbids nesting a seatbelt profile inside MICA's — that fails with `sandbox-exec: sandbox_apply: Operation not permitted` no matter what the config allows. The fix is `--disable-sandbox` on `swift build` / `swift test` / `swift run`, which disables only SwiftPM's *inner* manifest sandbox; MICA's own sandbox still fully applies and is the only boundary that matters. The canonical build command, already wired into the VS Code tasks:

```bash
swift build --disable-sandbox --scratch-path tmp/swift-build --cache-path tmp/swift-cache --manifest-cache local
```
