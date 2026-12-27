# Code review, 20 Oct 2026


## Scope and method

- Reviewed at `1c45900` (v1.18.8, build 70). The review began on `f970300` (v1.18.7); every finding was re-checked against v1.18.8 after the other agent committed it, and line numbers are v1.18.8's.
- Read-only: no build, test or run, because another agent was editing the workspace at the same time. Files were read with `git show HEAD:<path>`.
- Two phases, following the big-code-review skill: Phase 1 listed candidates, and Phase 2 re-checked each one against the code (including SwiftTerm's `LocalProcess.swift` from `tmp/swift-build/checkouts/`). False positives are listed at the end.
- Since the previous review (`code-review-2026-10-16.md`, all 22 issues resolved in v1.12.0), about 100 commits have landed: protocol sessions, the iOS app, the instance → session rename, the NSMenu File menu and the attention rework.


## Resolutions (v1.19.0, build 72)

The human decided each issue. All tests pass on the host, including the new ones.

| Issue | Decision             | What was done                                                                                                                                                                                     |
| ----- | -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 001   | Fix                  | The pid is captured before signalling; `shouldEscalate(capturedPid:currentPid:)` guards the SIGKILL; `waitpid` removed                                                                            |
| 002   | Remove the dashboard | `DashboardPage.swift`, the `/` routes and `HTTPResponse.html` deleted; the JSON API is unchanged; `/` is a 404                                                                                    |
| 003   | Leave alone          | the human: notifications stay as they are                                                                                                                                                         |
| 004   | Fix                  | `SessionRowPresentation.remoteState` is the one mapping (`Tone.remoteState` deleted); `isWaitingOnUser` excludes `.paused`                                                                        |
| 005   | Remove               | The menu probe and `menuNeedsUpdate` are gone                                                                                                                                                     |
| 006   | Remove               | `menuEpoch` is gone                                                                                                                                                                               |
| 007   | Fix                  | `status.md`, `functional-design.md`, `technical-design.md`, `feature-inventory.md` and `remote-access-design.md` updated                                                                          |
| 008   | Backlog              | `product-backlog.md`, Smaller items                                                                                                                                                               |
| 009   | Fix                  | Hook v3: a shared every-byte OSC 7 encoder; the first backup is kept and later ones are timestamped; an awk cut to each block's own end line; an unbalanced file is refused (`unsafe-to-upgrade`) |
| 010   | Fix                  | `route(_:for:)` delivers only the current pane's events; `startRestartedPane` and `shutDown()` detach the old panes; the hook-install task is cancelled                                           |
| 011   | Fix (new)            | the human: after quit, the Dock sometimes showed MACS "still running in the background". Children outlived the app; `ChildReaper` now waits for them at quit and SIGKILLs any survivors           |

Found while fixing:

- **The v2 hook cut stopped early.** The old `sed` end pattern also matched the v1 last line, which a v2 block contains. Upgrading a v2 block would have left its tail behind. The awk cut fixes this.
- **`$HOME` never expanded.** The installer single-quoted its paths, so the default `$HOME/.zshrc` was literal on the remote.
- **Three tests broken by renames.** `RemoteServerHostTests.rejectWritesNReturnThroughTheHub` and `MacsRemoteAPITests.aV113PayloadStillDecodes` (both rename slips, since v1.18.0), and `ProtocolPaneProcessTests.aTurnRunsThroughTheStandIn` (❓ vs 💤 for idle, since v1.18.6). All three now pass.


## Critical


### ISSUE-001: SIGKILL escalation can signal pid 0, which kills MACS's own process group

- **Location:** `Sources/fx-macroscope/Terminal/SwiftTermPane.swift:131-141`; SwiftTerm's `LocalProcess.swift:471-528`.
- **Problem:** `terminate()` sends SIGTERM, then 0.5 s later runs `kill(process.shellPid, SIGKILL)`, guarded only by `self.isRunning`. SwiftTerm's `childDidExit` sets `state.shellPid = 0` as soon as the child exits. It then drains output for up to `drainTimeout` (0.5 s) and only after that hops to the main queue to call `processTerminated`, which is where `isRunning` becomes false (line 211). So for up to about 0.5 s after the shell has exited, `isRunning` is still true while `shellPid` is already 0. The escalation timer often fires inside that window: the SIGTERM went out at t=0, and a shell that obeys it exits shortly before t=0.5 s. `kill(0, SIGKILL)` sends SIGKILL to every process in the caller's process group. That includes FXMacroscope itself, plus a launching terminal's job when started via `macs`/`swift run`. The following `waitpid(0, …, WNOHANG)` reaps any child at all, which can steal the exit status SwiftTerm's own reaper is waiting for. Paths that hit this: Restart, Reopen as…, closing a tab and closing a window, whenever the shell exits on SIGTERM. A non-interactive shell or `ssh` exits on SIGTERM; an interactive zsh usually ignores it.
- **Solution:** Read the pid once and guard on it; drop the `waitpid`, because SwiftTerm reaps its own child:

  ```swift
  guard let self, self.isRunning, let pid = terminalView.process?.shellPid, pid > 0 else { return }
  kill(pid, SIGKILL)
  ```

  Add a unit test with a fake process whose `shellPid` is 0 to pin the guard. Optionally, capture the pid at `terminate()` time and compare it with the current `shellPid` before sending SIGKILL, so a reused pid is never signalled either.


## Major


### ISSUE-002: the web dashboard broke in the v1.18.0 rename: no sessions listed, and Send, Approve and Reject all return 400

- **Location:** `Sources/fx-macroscope/Remote/DashboardPage.swift:99, 113, 166-181`; `Packages/MacsRemoteAPI/Sources/MacsRemoteAPI/RemoteModels.swift:75-77`; `Sources/fx-macroscope/Remote/RemoteServer.swift:209, 218, 244`.
- **Problem:** `e7c9d54` renamed the dashboard's JavaScript as well as the Swift, but the wire keys were deliberately pinned to the old spellings. The page now reads `space.sessions`, but the JSON key is still `"instances"` (`CodingKeys.sessions = "instances"`), so `space.sessions` is `undefined`. On the list view, `for (const i of undefined)` throws, so the dashboard never renders a session. It also posts `{session: id}` to `/send` and `/approve`, but the server reads `json["instance"]`, so every Send, Approve and Reject gets `400 Bad Request`. The iPhone app goes through `RemoteClient` and the pinned CodingKeys, so it is unaffected. That is likely why nobody noticed. No test exercises the page's JavaScript against the wire format.
- **Solution:** Change the page back to the wire spellings (`space.instances`, `{instance: id, …}`), keeping "session" in visible text and JS variable names. Add a test that checks the page source contains the actual `CodingKeys` raw values, for example `#expect(DashboardPage.html.contains("." + "instances"))` alongside the `/send` key. Then a future wire rename fails the test instead of quietly breaking the browser.


### ISSUE-003: a withdraw can arrive before the notification is posted, leaving a stale banner

- **Location:** `Sources/fx-macroscope/App/AttentionNotifier.swift:43-60, 99-107`.
- **Problem:** `notify` is asynchronous. It calls `getNotificationSettings`, hops to the main actor, possibly calls `requestAuthorization` (another hop), then `post`, and only `post` inserts the id into `posted`. `withdraw` runs `guard posted.remove(id) != nil else { return }`. If the human answers or selects the session in that gap, the withdraw is a no-op, the post then lands, and the banner stays in Notification Centre for an ask that is already over. The gap is milliseconds on a warm path, but on the first-ask path it lasts as long as the authorization prompt is open. v1.18.8 changed when `notify` is called, not this ordering.
- **Solution:** Record the intent synchronously. Insert into a `pending` set in `notify`. Have `withdraw` remove the id from `pending` (and from `posted`, followed by `removeDeliveredNotifications` as now). Have `post` bail out if the id is no longer pending. A generation counter per id works equally well.


## Minor


### ISSUE-004: the idle and paused states differ between the Mac, the phone and the attention logic

- **Location:** `Sources/fx-macroscope/App/AppModel+Remote.swift:114-129`; `Sources/fx-macroscope/Views/SessionRowPresentation.swift:28-29`; `Packages/MacsRemoteAPI/Sources/MacsRemoteAPI/RemoteModels.swift:57-66`; `Sources/fx-macroscope/Model/TitleActivity.swift:40`; `DashboardPage.swift:37, 41, 140-141`.
- **Problem:**
  - `SessionRowPresentation` gives `(.running, .idle)` the label "Running" with tone `.running`. `remoteState` then maps the `.running` tone with `.idle` activity to `"working"`, so the phone says Working for a MICA that is idle.
  - The `.waiting` → `.idle` → `"idle"` branch can never run, because idle never gets the waiting tone. `RemoteState` also has no `idle` case, and the dashboard's `label()` has no `idle` word.
  - Separately, `RemoteState.isWaitingOnUser` and the dashboard CSS treat `paused` as waiting on the user (orange, counted in `attentionCount`). The Mac's `TitleActivity.isAnOpenAsk` deliberately excludes pause: "the user typed it at the keyboard, so they know". The phone therefore badges a session that the Mac doesn't.
- **Solution:** Map `.running` + `.idle` to `"running"`, matching the Mac row, and delete the unreachable branch. Decide whether paused counts as attention, then make `isWaitingOnUser` agree with `isAnOpenAsk`. If paused stays orange on the phone, write down why. Add a table-driven test over every (state, activity) pair that asserts the Mac label and the wire state agree.


### ISSUE-005: the menu probe overwrites its log on every line

- **Location:** `Sources/fx-macroscope/App/AppFileMenu.swift:29-33`; `docs/status.md:97`.
- **Problem:** `probe` calls `String.write(to:atomically:false)`, which truncates and rewrites the file, so the log only ever holds the last line. `status.md` says the probe "serializes its appends". That was true of the SwiftUI-era logger, not of this one. Minor because the probe is a diagnostic that is off by default. Also, `menuNeedsUpdate` (138-141) calls `resolvedModel()` twice for one probe line.
- **Solution:** Append through a `FileHandle` (`seekToEndOfFile` + `write`, creating the file if it is missing), or delete the probe now that the NSMenu fix is verified. Bind `let model = resolvedModel()` once.


### ISSUE-006: `menuEpoch` is dead state

- **Location:** `Sources/fx-macroscope/App/WindowManager.swift:51, 183, 207-211`.
- **Problem:** `menuEpoch` is still incremented after the URL flush and in `noteBecameKey`, and its doc comments still explain how it forces the SwiftUI `Commands` body to re-derive. Nothing reads it any more: `git grep menuEpoch` finds only those writes. The File menu is an NSMenu now, validated when it opens. Because `WindowManager` is `@Observable`, every focus change also triggers a pointless observation notification.
- **Solution:** Delete the property and its two increments, and rewrite the two comments to say the NSMenu validates when it opens. Keep the one-tick `DispatchQueue.main.async` flush deferral only if it is still wanted for a reason other than the menu. Its comment currently gives the menu as the only reason.


### ISSUE-007: stale and inconsistent docs

- **Location:** `docs/status.md:3, 18, 75-83`; `docs/functional-design.md:43`; `docs/technical-design.md:20`.
- **Problem:**
  - `status.md` line 3: the header says "Last updated … with **v1.18.4**" while HEAD is v1.18.8. It labels both build 66 and build 63 as v1.18.4, and repeats "**v1.18.3** (build 61): **v1.18.3** (build 61)".
  - `status.md` line 18 and the hand-check steps at 75-83 still say ⌥⌘T opens a protocol session. Since v1.18.1, ⌘T is New Session Tab and ⌥⌘T is New Shell Tab.
  - `functional-design.md:43`: "MACS refuses to start at all when that config is missing or unusable". Since v1.12.0 it shows a warning and keeps running (`AppDelegate.swift:22-35`).
  - `technical-design.md:20`: still says `Instance`/"instance" throughout, despite the v1.18.0 rename. It says `.macrospace` files open via ⌘⇧O, which is now ⌥⌘O. It says the app "notifies when an off-screen instance's title changes into waiting", which v1.18.8 replaced with the at-the-ask `alertIfUnseen` rule.
- **Solution:** Refresh the `status.md` header to v1.18.8 and fix the duplicate labels. Change the hand-check shortcuts to ⌘T. Correct the functional design's startup sentence. Apply the instance → session rename to `technical-design.md`, fix the shortcut, and describe v1.18.8's notification rule.


### ISSUE-008: every remote request rebuilds the whole session list to find one owner

- **Location:** `Sources/fx-macroscope/Remote/RemoteHub.swift:155-163`, called from 145, 151, 177 and 189.
- **Problem:** `owner(of:)` evaluates `provider.remoteSessions` for each publication until it finds a match. That builds a `SessionRowPresentation` and a `RemoteSession` for every session, just to compare ids. The phone polls `/screen` and `/transcript` every few seconds per open session, so this is constant waste on the main actor. It is cheap at today's sizes but grows with session count × publications × pollers.
- **Solution:** Add `func owns(_ id: Session.ID) -> Bool` to `RemoteSpaceProviding`, implemented as `store.session(id) != nil`, and use it in `owner(of:)`.


### ISSUE-009: risks in the remote cwd-hook installer and the OSC 7 encoding

- **Location:** `Sources/fx-macroscope/Terminal/RemoteCwdShim.swift:36, 49-72`; `Sources/fx-macroscope/Terminal/ZDotDirShim.swift:66`.
- **Problem:**
  - The upgrade's `sed` range `/^# marker/,/^(v1Last|end)$/d` deletes everything to the end of the file if the end line is missing or was edited, for example when the user changed the hook's last line by hand. This silently truncates the user's `.zshrc` past the block.
  - The backup `cp` runs on every install or upgrade and overwrites the previous backup. A second upgrade replaces the pristine copy with an already-modified one.
  - Both hooks percent-encode only spaces. A path containing `%`, `#`, `?` or non-ASCII produces a `file://` URL that `URL(string:)` rejects or mis-decodes, so `OSC7.path` drops it and the session's directory stops updating.
- **Solution:**
  - Before running `sed`, check the end marker exists: `grep -q "^(end)$"` or count marker lines, and refuse with a clear message otherwise.
  - Back up only when no backup exists, or write timestamped backups.
  - Percent-encode every byte outside the unreserved set in the zsh hook, using a small loop over `$PWD` (test it on a real zsh), or emit the path raw and decode leniently on the Swift side. Add tests with `%` and non-ASCII paths.


### ISSUE-010: a late exit from a replaced pane still reaches the session

- **Location:** `Sources/fx-macroscope/App/AppModel.swift:222, 332-410, 553-572`.
- **Problem:** Each pane's `onEvent` closure routes by session id, and nothing detaches it. On Reopen as…, `startRestartedPane` builds a new pane and replaces `panes[id]`, but the old pane still holds its closure. If the old process's exit came after `restartTimeout` (5 s, possible when SIGKILL is delayed, as with a hung `ssh`), then once the user restarts again, the stray `.exited` from the dead pane lands on the new session. That marks a running session exited, or worse, consumes a later `restarting` entry. Separately, `installHookTask` is stored but never cancelled. Closing the window mid-install leaves a Task running until ssh's 10 s connect timeout, then it writes to a model that is shutting down.
- **Solution:** Clear the old pane's handler (`oldPane.onEvent = nil`) when replacing it in `startRestartedPane`, and when `watchRestart` gives up. Alternatively, tag events with the pane's identity and ignore any whose pane isn't `panes[id]`. Cancel `installHookTask` in `shutDown()`.


## False positives dropped in Phase 2

- **`promptToClose(save: model.saveDocument())` saves eagerly.** It doesn't: the parameter is an `@autoclosure`.
- **`PublishToken.matches` leaks the token length through timing.** The length mismatch is folded into `diff` before the loop, and the `zip` loop runs over the shorter input. That reveals at most the length of the input the attacker sent, which the attacker already knows; the expected token has a fixed length anyway. No change needed.
- **`LineFramer` quadratic re-scan.** `firstIndex` restarts from the front after each removal, but it removes as it goes, so each byte is scanned once per chunk. Fine.
- **`MicaSession.end` signals a reused pid.** `process.isRunning` is checked immediately before `kill`, and Foundation's `Process` reaps the child only after it updates `isRunning`. The window is theoretical. Not worth changing.


## Not reviewed in depth

The iOS views (`TranscriptScreen`, `SessionView`, `SpaceView`), `RemoteBrowserModel`/`RemoteBrowserView`, `HostStore`/`HostsFile` past their load paths, and the `scripts/` shell tools were skimmed, not audited. A follow-up pass could cover them.
