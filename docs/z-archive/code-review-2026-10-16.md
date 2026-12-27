# Code review, 16 Oct 2026 (v1.11.1)


## Resolution (v1.12.0, 17 Oct 2026)

The human asked for every issue to be fixed as recommended, with four exceptions. All are addressed in v1.12.0:

| Issue     | Outcome                                                                                                                                      |
| --------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| ISSUE-001 | Fixed: `ZDotDirShim` writes a `.zshenv`/`.zprofile`/`.zshrc` trio; the `.zshrc` restores `HISTFILE` and `ZDOTDIR` and sources the user's own |
| ISSUE-002 | Fixed: closing the published window unpublishes and stops the server                                                                         |
| ISSUE-003 | Fixed: `captureComposition()` reads no screens; only saving does                                                                             |
| ISSUE-004 | Fixed: `/screen` sends the last `lines` (default 400, max 2000), cut server-side (SwiftTerm's `Terminal` isn't public)                       |
| ISSUE-005 | Fixed: connections keyed by identity and dropped on `.cancelled`; 10 s idle timeout                                                          |
| ISSUE-006 | Fixed: `RequestReader` checks the token at head-parse, caps head (431) and body (413), rejects negative lengths                              |
| ISSUE-007 | Fixed: a closed window's untitled number is freed                                                                                            |
| ISSUE-008 | Fixed: `openMacroSpace(_:in:file:)` is the one adoption point, baseline = the restored composition                                           |
| ISSUE-009 | Fixed with the human's exception: the Bonjour local host name, `.local` kept                                                                 |
| ISSUE-010 | Fixed: token account is `file:<path>` / `microspace:<id>`, legacy account read once; a Keychain failure warns in the sheet                   |
| ISSUE-011 | Fixed: remote hook block v2 (preexec `133;B`, end marker); the installer upgrades v1 in place after a backup                                 |
| ISSUE-012 | Fixed: `queueForColdLaunch` runs before the shell branch                                                                                     |
| ISSUE-013 | Fixed: closing clears pending restarts; a 5 s timeout ends a stuck restart; no relaunch into `/` when the microspace is gone                 |
| ISSUE-014 | Fixed: `JSONValue` keeps numbers and other shapes                                                                                            |
| ISSUE-015 | Fixed: no NSAlert fallback; with no prompt injected an edited close stops                                                                    |
| ISSUE-016 | Fixed: `macroSpace(of:)`, the `makeModel()` fallback, `script(host:)` and `delete(for:)` removed                                             |
| ISSUE-017 | Fixed: a POSIX-sh percent-encoder in `scripts/macs`; no python3                                                                              |
| ISSUE-018 | Fixed: `pendingURLs`, `publishedEntryID`, `server` are `private(set)`, their writers in `WindowManager.swift`; `pendingURLCount` gone        |
| ISSUE-019 | Fixed as the human chose: warn at launch, keep running, publishing off                                                                       |
| ISSUE-020 | Recommendation only (the human): ordered steps added to the backlog's "Publish hardening" item                                               |
| ISSUE-021 | Fixed: docs pass across the technical, functional and remote-access designs, hard-won knowledge, status and the dashboard comment            |
| ISSUE-022 | Fixed (after v1.12.0): the `swift-test` safe script prints every failure line before the tail                                                |


## Scope and method

A two-phase review using the `big-code-review` skill, run overnight and unattended, against `e8dd435` (v1.11.1). This is a report only: nothing has been fixed.

- **Phase 1** read every source file under `Sources/fx-macroscope/` (all five directories, 5,943 lines), the four `scripts/`, a skim of `Tests/`, `.fx-microagent/AGENTS.md`, and every file in `docs/`. It produced a list of candidate issues.
- **Phase 2** checked each candidate against the code again, reproducing it where the sandbox allowed:
  - zsh startup-file order, with a scratch `HOME` and `ZDOTDIR`;
  - `URL(string:)` with a curly-apostrophe host name;
  - SwiftTerm's `getBufferAsData` source.

  False positives are listed at the end with the reason each was dropped.

No critical issues were found. Of the major issues, two are real bugs the human will notice: shell tabs skip `~/.zprofile` and `~/.zshenv` (ISSUE-001), and closing the published window leaves the phone showing it (ISSUE-002). Two are performance problems that grow with scrollback (ISSUE-003, ISSUE-004). Two are hardening gaps in the publish server (ISSUE-005, ISSUE-006).


### Critical issues

None.


### Major issues

**ISSUE-001: Shell tabs skip the user's `~/.zshenv` and `~/.zprofile`, and write history into the cache**

- **Location:**
  - `Terminal/TerminalPane.swift:44-58` (`LaunchCommand.shell` sets `ZDOTDIR`).
  - `Terminal/ZDotDirShim.swift:21-59` (the shim writes only `.zshrc`).
- **Problem:**
  - zsh reads all of its startup files from `$ZDOTDIR`: `.zshenv`, `.zprofile`, `.zshrc` and `.zlogin`. The shim directory holds only a `.zshrc`, and that `.zshrc` hands back only to the user's `.zshrc`.
  - So every ⌘⇧T shell (local) silently skips `~/.zshenv`, `~/.zprofile` and `~/.zlogin`. The human has `~/.zshenv` and `~/.zprofile`, and `~/.zprofile` is where Homebrew's `shellenv` usually sets `PATH`.
  - Reproduced with a scratch `HOME` holding marker files. With the shim's `ZDOTDIR`, `zsh -l -i` printed only `SHIMRC ZSHRC`. Without it, the same command printed `ZSHENV ZPROFILE ZSHRC`.
  - There is a side effect. `/etc/zshrc` sets `HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history`, so shell-tab history goes to `~/.cache/fx-macroscope/zdotdir/.zsh_history`, which exists on this Mac. It never reaches `~/.zsh_history`, and clearing the cache deletes it.
  - MICA sessions are not affected, because they don't set `ZDOTDIR`.
- **Solution:**
  - Follow the pattern used by VS Code's and iTerm2's shell integration: generate all four files in the shim directory.
  - Each one sources the user's own copy, from `${USER_ZDOTDIR:-$HOME}/.zshenv`, `.zprofile` and so on.
  - The shim's `.zshrc` sets `ZDOTDIR` back to the user's value before it sources the user's `.zshrc`. That also puts `HISTFILE` and any later `ZDOTDIR` lookups back where the user expects.
  - Extend `ZDotDirShimPromptTests` to run the marker-file experiment above, and to assert that `HISTFILE` resolves under the scratch `HOME`.

**ISSUE-002: Closing the published window leaves the phone serving a ghost**

- **Location:**
  - `App/WindowManager.swift:156-163` (`unregister`).
  - `App/WindowManager+Publishing.swift:61-67` (`unpublish`).
  - `Remote/RemoteHub.swift:45` (`provider` is a strong reference) and `:103-111` (`send`).
  - `App/AppModel+Remote.swift:32-35` (`remoteSend`).
- **Problem:**
  - `unregister` shuts the model's panes down and drops the entry, but never touches the hub. `hub.provider` keeps a strong reference to the closed window's model, and the server keeps listening.
  - Every `/state` poll then reports that model's frozen store, with every instance still marked running.
  - A reply from the phone reaches `hub.send`, which finds the instance in `remoteInstances`, records the write and returns `.sent`. Then `remoteSend` drops it silently, because `isPublished()` is now false. So the phone reports success for text that went nowhere.
  - The model, its store and its document stay in memory until something else is published.
  - `unpublishingAClosedWindowStopsEverything` (WindowManagerPublishTests.swift:89-96) checks only that `publishedEntry` is nil, so it passes regardless.
- **Solution:**
  - In `unregister`, call `unpublish()` when the model being unregistered is `hub.provider`. That also stops the server and clears `share`.
  - Strengthen the test: after closing, `hub.snapshot()` should be nil and `hub.authorize(token)` should be false.

**ISSUE-003: Every second of output re-reads every pane's whole scrollback**

- **Location:**
  - `App/AppModel.swift:421-437` (`observeStore` and `storeChanged`).
  - `App/AppModel.swift:404-415` (`captureDocument` and `paneScreenText`).
  - `Model/MicroSpaceStore.swift:351-357` (`recordActivity`) and `:111` (the scrollback capture).
  - `Terminal/SwiftTermPane.swift:18`, `:53-57` and `:92-94`.
  - `Terminal/Scrollback.swift:10` (50,000 lines).
- **Problem:**
  - `observeStore` tracks `store.instances`. `recordActivity` changes an instance's `lastActivity` on every throttled output tick, which is once a second per pane producing output, so `storeChanged` runs that often.
  - Each run of `storeChanged` calls `captureDocument()`. That calls `getBufferAsData()` on **every** pane in the window, not just the one producing output. `getBufferAsData()` turns the whole normal buffer into a string, line by line, and that buffer can be up to 50,000 lines. Then `Scrollback.savedTail` splits the result.
  - The only consumer is `noteCompositionChanged`, and `normalized()` throws the scrollbacks away (`MacroSpaceDocumentController.swift:146`). It is all wasted work, on the main actor.
  - The cost grows with the number of panes × their history × how many are active. With MICA sessions running all day it may become visible as UI hitching.
- **Solution:**
  - Build the dirty-check snapshot without a screen reader: `store.macroSpace(in:)` with its default `{ _ in nil }`.
  - Read the screens only in `saveDocument`, `saveDocumentAs` and `promptToClose`, which are the paths that write a file.
  - Optionally, stop `observeStore` from firing on `lastActivity` at all, for example by tracking a store "composition revision" counter.
  - Add a test that a pane's screen reader is never called on output events.

**ISSUE-004: The phone's output drawer pulls the whole 50,000-line buffer every 4 seconds**

- **Location:**
  - `Remote/DashboardPage.swift:186` (sends `&lines=400`).
  - `Remote/RemoteServer.swift:161-167` (ignores it).
  - `App/AppModel+Remote.swift:26-30` (its doc comment says the text is "trimmed to the tail the phone asked for").
- **Problem:**
  - The page asks for 400 lines, but the server never reads `lines`. It sends the pane's entire buffer as text.
  - Every open drawer re-fetches it on every 4-second poll (`DashboardPage.swift:126-131`). That is a full-buffer translation on the main actor plus megabytes over Wi-Fi or Tailscale for a long session.
  - The doc comment on `remoteScreen` describes trimming that doesn't happen.
- **Solution:**
  - Read `lines` in `screen(_:)`, cap it (say 1–2,000, defaulting to 400), and return only the tail.
  - Better still, add a tail-only reader to `SwiftTermPane` that walks from the bottom of the buffer, so the whole buffer is never turned into text.
  - Fix the doc comment, and add a server test that `lines` is honoured.

**ISSUE-005: Publish server connections are never released**

- **Location:** `Remote/RemoteServer.swift:31` and `:92-98` (`accept`).
- **Problem:**
  - Every accepted `NWConnection` is appended to `connections`, and nothing ever removes it. Cancelling a connection after the response doesn't take it out of the array, and neither does the `.failed` handler.
  - The server answers one request per connection. The dashboard polls `/state` every 4 seconds, and drawers poll `/screen` as well, so an open phone page leaks roughly 900–2,000 connection objects an hour.
  - They are freed only by `stop()`.
- **Solution:**
  - Remove the connection from the array when it reaches `.cancelled` or `.failed`, in `stateUpdateHandler` (hopping to the main actor).
  - Or don't keep the array at all, and track only what `stop()` needs.
  - A host test can open N connections and assert the count goes back to zero.

**ISSUE-006: Unauthenticated peers can make the server buffer unlimited data**

- **Location:** `Remote/RemoteServer.swift:103-133` (`receiveRequest`) and `:142-148` (`answer`).
- **Problem:**
  - The head is re-parsed from an ever-growing `buffer` with no size cap.
  - For POSTs, the server waits for whatever `Content-Length` the client claims, again with no cap.
  - The token is checked only in `answer`, after the whole body has arrived.
  - There is no read timeout either. So while a window is published, any LAN or Tailscale peer can hold connections open, or stream gigabytes into memory, without knowing the token.
  - FXMacroscope hosts all of the human's MICA sessions, so running out of memory would take every one of them down.
- **Solution:**
  - Cap the head at about 16 KB and the body at about 64 KB (`/send` bodies are tiny); over the cap, answer 413 and close.
  - Check the token as soon as the head parses, before reading the body.
  - Add an idle timeout per connection, so slow or stalled connections are closed.
  - This fits the backlog's "Publish hardening" item and can ship ahead of HTTPS.


### Minor issues

**ISSUE-007: Untitled numbers are never freed**

- **Location:** `App/WindowManager.swift:38-40`, `:156-157` and `:170-176`.
- **Problem:**
  - `assignUntitledNumber` inserts into `untitledNumbers`, but nothing removes from it. `unregister` only clears the model's own copy, through `releaseUntitledNumber()`.
  - So after closing "Untitled 2", the next ⌘N window is "Untitled 3", not "Untitled 2". The doc comment ("a closed one's number is freed for the next") is wrong.
- **Solution:** In `unregister`, remove the model's `documents.untitledNumber` from the set before releasing it. Add a test: open two windows, close the second, open a third, and expect "Untitled 2".

**ISSUE-008: The three macrospace-open paths disagree on when a window adopts the file**

- **Location:** `App/WindowManager+MacroSpaces.swift:83-85` (`openMacroSpace`), `:165-168` (`handleMacroSpaceFile`) and `:187-189` (`openMacrospaceIn`).
- **Problem:**
  - `openMacroSpace` adopts with `file: nil` when the window's microspace count equals `restored.count`.
  - Its two callers then adopt the **file** only when the count equals `document.microspaces.count`. That count includes duplicates, and entries `usableMicroSpaces` skipped (missing local folders, unregistered hosts).
  - So a file with one missing folder opens with the right content but stays "Untitled". ⌘S then opens Save As instead of saving to the file the human just opened.
  - Also, the `nil`-file adoption records the full document, missing entries included, as the saved baseline. So the window reads as edited the moment it opens.
- **Solution:**
  - Have `openMacroSpace` return whether it filled an empty window, and adopt in exactly one place, with the file URL passed in.
  - Decide whether the baseline is the file as written or what actually opened. The "missing entries" hand check (product backlog, macrospaces section) suggests the latter.

**ISSUE-009: The publish URL uses the computer name, not the local host name**

- **Location:** `App/WindowManager+Publishing.swift:83-98` (`localHostName`); also used for `FX_MACS_CLIENT_HOST` through `Terminal/TerminalPane.swift:89-91`.
- **Problem:**
  - `Host.current().localizedName` is the **computer name** ("the human’s MacBook Air" on a stock Mac). It gets lowercased and its spaces become hyphens, but it is not the Bonjour `LocalHostName`. The doc comment claims "the system's advertised local host name verbatim".
  - The two only match on this Mac because both are `example-mac`.
  - On a stock-named Mac, the apostrophe survives. In the sandbox, `URL(string:)` turned `jane’s-macbook-air.local` into `xn--janes-macbook-air-example.local`, which won't resolve, while the real name is `Janes-MacBook-Air.local`.
- **Solution:** Read `SCDynamicStoreCopyLocalHostName(nil)` (SystemConfiguration), and fall back to the slug only when that's nil. Test the slug with an apostrophe and a non-ASCII name.

**ISSUE-010: The phone's token is keyed on the first microspace's name, and save errors are swallowed**

- **Location:**
  - `App/WindowManager+Publishing.swift:43`, `:56` and `:100-104`.
  - `Remote/PublishTokenStore.swift:4-6` (doc comment) and `:54-61` (`delete`).
- **Problem:**
  - Two windows whose first microspaces share a folder name (say `~/a/proj` and `~/b/proj`, or a local and a remote `proj`) share one Keychain item. So publishing one reuses the other's token.
  - Reordering the sidebar changes the account, which quietly mints a new token and breaks yesterday's QR code.
  - An empty window uses the account `"macrospace"`.
  - `try? tokenStore.save` swallows Keychain failures, although the store's doc says "errors surface to the publish sheet". The token works until the next relaunch, then changes.
  - `delete(for:)` has no callers.
- **Solution:**
  - Key the account on something stable: the macrospace file's path once saved, else the first microspace's **ID** (the full path, or `ssh://uuid/path`).
  - Put a save failure into `share.error`.
  - Delete `delete(for:)`, or use it on Rotate.

**ISSUE-011: Remote shells never show "Working"**

- **Location:** `Terminal/RemoteCwdShim.swift:21-32` versus `Terminal/TerminalPane.swift:197-201` (the `commandStarted` doc).
- **Problem:**
  - The remote `.zshrc` block installs only the `precmd` OSC 7 hook. It has no `preexec` OSC 133;B line.
  - The `TerminalEvent.commandStarted` doc says remote shells with the hook installed "carry the same `preexec` line", but they don't. Remote shell rows go Running → Running and never show Working.
- **Solution:**
  - Add the `preexec` line to `zshrcBlock()`, and assert it in `theHookEmitsOsc7InTheRemoteShell`.
  - Hosts that already have the hook won't pick it up, because the marker check makes reinstalling a no-op. Version the marker, or have the installer replace the block.
  - Or fix the doc comment instead, if remote Working isn't wanted.

**ISSUE-012: Shell URLs on a cold launch skip the queue**

- **Location:** `App/WindowManager+URLRouting.swift:29-33` (compare `:36-44`).
- **Problem:**
  - A directory URL that arrives before any window registers is queued, so SwiftUI's default window picks it up.
  - A `--open-as=shell` URL skips that check and calls `urlTargetWindow()`. With no entries, that spawns a new AppKit window, so `macs --open-as=shell <dir>` on a cold launch may end up with two windows: the spawned one plus SwiftUI's default one.
  - This needs the app running to confirm, so it wasn't hand-checked.
- **Solution:** Move the `entries.isEmpty, !didRegisterAnyWindow` queueing ahead of the `shell` branch, so every directory URL takes the same path. Add a test next to the existing cold-launch tests (`WindowManagerTests.swift:57` and `:142`).

**ISSUE-013: Restart edge cases**

- **Location:**
  - `App/AppModel.swift:289-310` (`restartInstance`).
  - `:312-315` (`restarting` and `restartTails`).
  - `:319-321` (`microspace(of:)`).
  - `:257-270` (`closeInstance`).
- **Problem:**
  - If the old process ignores SIGTERM, no exit event arrives. The row stays "Starting" and never relaunches, and there's no timeout or escalation. This is related to the "Keep in mind" note about SIGTERM without escalation.
  - Closing an instance mid-restart leaves its id in `restarting` and its tail in `restartTails`. That's a small leak, and harmless otherwise.
  - `microspace(of:)` falls back to launching in `/` rather than refusing.
- **Solution:**
  - Clear both maps in `closeInstance` and `closeMicroSpace`.
  - Add a restart timeout that falls back to a forced kill, or mark the row failed.
  - Have `startRestartedPane` bail out when the microspace is gone, instead of launching in `/`.

**ISSUE-014: `/send` with a numeric `submit` is a 400**

- **Location:** `Remote/HTTPMessage.swift:25-46` (`JSONValue`).
- **Problem:** `JSONValue` decodes only objects, booleans and strings. `{"submit": 1}`, or any number anywhere in the body, makes the whole object fail to decode, so `json` becomes `[:]` and the server answers 400. The dashboard sends `true`, so it is unaffected today.
- **Solution:** Add a `.number(Double)` case, or `.null` and a catch-all that ignores unknown values. Treat a non-zero number as true for `submit`.

**ISSUE-015: Duplicated save-changes prompt**

- **Location:** `App/MacroSpaceDocumentController.swift:106-131` versus `App/WindowManager+MacroSpaces.swift:211-233` (`askToSaveChanges`).
- **Problem:**
  - `promptToClose` carries a complete `NSAlert` fallback, word for word the same as `askToSaveChanges`.
  - `register` always installs `confirmShouldClose`, so the fallback runs only for unregistered models, where it would pop a real modal (tests avoid that path by luck).
  - It also puts AppKit UI inside a model-layer controller.
- **Solution:** Drop the fallback. When nothing is injected, treat the answer as `.cancel`, or make `confirmShouldClose` non-optional.

**ISSUE-016: Dead and test-only code**

- **Location:**
  - `App/WindowManager+MacroSpaces.swift:8-19`: `macroSpace(of:)` is used only by `WindowManagerTests.swift:291,301`, and duplicates `AppModel.captureDocument`.
  - `App/WindowManager+MacroSpaces.swift:60`: `?? (entries.isEmpty ? makeModel() : nil)` is unreachable in production. `urlTargetWindow()` already spawns a window when there are no entries. In tests, where spawning does nothing, it creates a model that is never registered.
  - `Terminal/ZDotDirShim.swift:23`: `script(host:)` ignores its `host` parameter. The script uses zsh's `$HOST`.
  - `Remote/PublishTokenStore.swift:54-61`: `delete(for:)` (see ISSUE-010).
- **Solution:**
  - Have the tests call `captureDocument()` and delete `macroSpace(of:)`.
  - Drop the `makeModel()` fallback.
  - Remove the unused parameter.

**ISSUE-017: The `macs` CLI calls system `python3` to percent-encode**

- **Location:** `scripts/macs:142` and `:149`.
- **Problem:** `/usr/bin/python3` on a fresh Mac is a stub that triggers the Command Line Tools install dialog. On this Mac it works, but it goes against the house rule (never call `python3` directly) and adds a dependency to a shell script that otherwise stands alone.
- **Solution:** Percent-encode in POSIX `sh`: an `od`/`printf` byte loop, about 10 lines. Keep `ShimParityTests` as the guard.

**ISSUE-018: v1.11.1 loosened `WindowManager` encapsulation**

- **Location:** `App/WindowManager.swift:16` (`pendingURLs`), `:52` (`publishedEntryID`), `:61` (`server`) and `:65` (`tokenStore`); also `spawn`.
- **Problem:**
  - Moving code into `WindowManager+…` extensions in separate files forced `private` state up to `internal`. Anything in the module can now change the URL queue, the published entry or the server directly.
  - `pendingURLCount` exists only to give tests the read access that `pendingURLs` itself now allows.
- **Solution:** Use `private(set)` where only reads escape (`pendingURLs`, `publishedEntryID`, `server`), and move the mutators that need to write into the main file. Delete `pendingURLCount`.

**ISSUE-019: The required publish config gates the whole app (design question)**

- **Location:** `App/AppDelegate.swift:20-27`.
- **Problem:** Without `~/.config/fx-macroscope/config.toml` and a `[publish]` port, the app shows an alert and quits. This is the human's decision (14 Oct), but it means an optional feature stops a fresh machine from running terminals at all. The publish sheet already explains a missing port (`PublishSettings.missingMessage`).
- **Solution:** Worth one more look: warn once at launch and keep running, leaving publishing disabled. If the hard stop stays, no change is needed.

**ISSUE-020: `/send` over cleartext HTTP (accepted risk, recorded for completeness)**

- **Location:** `Remote/RemoteServer.swift:169-176`, `Views/PublishSheet.swift:67-73`.
- **Problem:**
  - Anyone holding the token can type arbitrary input into a live shell or MICA session.
  - The token travels in the URL query over plain HTTP, so it shows up in Safari history and is visible to anyone on the path.
  - On a LAN without Tailscale, it can be sniffed.
- **Solution:** This is already documented, in the publish sheet's warning and the backlog's "Publish hardening" item. No action beyond that item, but ISSUE-006 should land first.

**ISSUE-021: Stale docs**

- **Location and problem:**
  - `docs/technical-design.md`:
    - line 17–19 still names `WorkspaceStore`, `WorkspaceValidator` and `WorkspacePicker`;
    - line 19 places `hosts.json` in `~/Library/Application Support/fx-macroscope/`, but it is in `~/.local/state/fx-macroscope/` (`Model/HostStore.swift:22-25`);
    - line 41's JSON example says `"version": 1`, but the writer emits 2;
    - line 24's host-test list is missing `RemoteServerHostTests` and `WindowSpawnHostTests`.
  - `docs/functional-design.md:37` still says the window shows "the selected instance as the subtitle", which was removed in v1.6.4 (`Views/ContentView.swift:32-36`).
  - `docs/remote-access-design.md`:
    - line 35 says "share button in the navbar", but it is the router icon;
    - it says "Window → Publish", but it is File › Publish to Phone…;
    - line 26 says `var published: Bool` on `WindowEntry`, but the code uses `publishedEntryID` on the manager;
    - line 91 says "233 sandboxed tests", but there are now 352.
  - `Remote/DashboardPage.swift:6` says "waiting instances first", but the page has used navbar order since v1.9.1.
  - `Terminal/TerminalPane.swift:197-201` (see ISSUE-011), and `App/AppModel+Remote.swift:26-27` (see ISSUE-004).
  - `docs/hard-won-knowledge.md:26` describes pushing as `run-shell-unsandboxed` with the human approving. The `git-push` safe script now pushes without a prompt. `docs/status.md:43` (item 18) still says to restart MICA so the tool appears, but this session already has it.
- **Solution:** Fix them in one docs pass, alongside whichever code fix touches each area.

**ISSUE-022: One flaky full host-suite run**

- **Location:** the `swift-test` safe script, full run (16 Oct, while shipping v1.11.1).
- **Problem:**
  - The first full host run exited 1, and the truncated tail didn't name the failing test.
  - The six host-gated suites (24 tests) passed when run alone, and a second full run passed.
  - Likely a timing-sensitive host test (window spawn, loopback server or PTY) racing the rest of the suite.
- **Solution:**
  - Have the safe script print the `✘` lines, not just the tail, so the next failure names itself.
  - If it recurs, serialise the host suites (`.serialized`) or widen their timeouts.


## Discarded in Phase 2 (false positives)

- **Double tilde expansion in `handleURL`** (`WindowManager+URLRouting.swift:17`, then `OpenAs.swift:87`). Expanding an already-expanded path is a no-op. It's redundant but correct, and not worth a change by itself.
- **`installCwdHook` tasks are not cancelled** (`AppModel.swift:157-174`). A second click replaces the task handle while the first keeps running, and whichever finishes last writes the report. Both runs are idempotent on the remote, thanks to the marker check, and the report names the host, so nothing goes wrong.
- **`WindowCloseGuard` plus `unregister` call `shutDown()` twice** (`WindowManager.swift:297`, `:158`). The second call finds `panes` empty. Harmless.
- **Dashboard XSS through instance titles.** Every interpolated field goes through `esc()` (`DashboardPage.swift:73`), which also escapes `"`. Ids are UUIDs the server generates.
- **Timing leak in `PublishToken.matches`.** The comparison folds over the presented bytes, and a length mismatch only sets the diff bit, so there is no early exit.
- **`HostStore` and `ZDotDirShim` swallow write errors.** Both are documented best-effort and never fatal, by design.
