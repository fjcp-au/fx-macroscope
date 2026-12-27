# Remote macrospace: design

**Status: RETIRED (30 Nov 2026, tour finding 25, backlog item 095928).**

- **Removed from MACS:** the remote macrospace window, File › Open Remote Macrospace…, the far link's banner, the tunnel and the far connection.
- **The code is archived** on the branch `archive/remote-macrospaces` (at b3959ef3), to bring back if the feature returns.
- **Kept:** scopekit's `HTTPHarnessTransport` (FXIsoscope uses it), the hosts and the ssh plumbing of remote microspaces (`SSHHost`, `HostStore`, `hosts.toml`).
- **History:** designed 19 Nov 2026; macs's steps 2 to 4 shipped (steps 2 and 3 in v1.149.0, step 4 in v1.150.0, its restore in v1.151.0); steps 5 and 6 were never done. The rest of this file is the design as made.

- **Goal:** a MACS window whose macrospace is a folder on another Mac, served by that Mac's lasting `fx-macroharness`, reached over an ssh tunnel. Its sessions, shells, browsing and file editing all go through the one harness, as a local window's do through its child harness.
- **Read:** maha's `docs/headless-harness-design.md` (what macs needs; steps 5 and 6) and `docs/remote-editing-findings.md` ("What is missing"), both in `../../microagent/fx-macroharness/docs/`; scopekit's `HarnessTransport.swift` and `Browse.swift`; isoscope's `HTTPHarnessTransport.swift`; this repo's `WindowHarness`, `AppModel+Editors`, `AppModel+Harness`, `LaunchCommand`, `MicroSpace`, `SSHHost`.
- **Marked "(inferred)":** anything I worked out rather than read; those are the places to check first.
- **Not in this design:** the remote harness's stop in the UI (step 6, over `--stop`); a Unix socket instead of loopback (maha: later); an anonymous remote harness (out of scope in maha's doc); a far Mac that is not macOS.


## What exists

- **The far side (maha, fx-macroharness 1.109.0):**
  - `fx-macroharness --listen --detach --root R` starts a lasting harness on loopback, or finds the one already holding R, and prints one JSON line: `format`, `version`, `pid`, `port`, `token` (64 hex), `root`, `started`, `harness`, `protocol`, `host {id, name}`.
  - `--status` and `--stop` take the same root; `--idle-exit SECONDS` (default 1800, 0 never) ends an idle harness; `--port` fixes the port.
  - State, lock and log are in `~/.local/state/fx-agents/macroharness/<key>.{json,lock,log}` on the far Mac; the key is a hash of the canonical root.
  - HTTP with a bearer token (401 without it): `GET /v1/stream?client=ID&received=N` (a 4 MiB resume log, a 15 s keep-alive) and `POST /v1/request?client=ID`.
  - A dropped client's sessions are kept for `--watcher-grace` (default two hours).
  - Only `share`, `unshare`, `add-folder` and `remove-folder` are local-only.
- **The near side, already here:**
  - `MicroSpace.Location` has `.remote(SSHHost, path:)`; `SSHHost` has `connectionOptions` and `quote`; `HostStore` and `HostsFile` keep hosts in `hosts.toml`. Nothing in the interface reaches them since v1.29.0.
  - `LaunchCommand.RemoteTarget` carries a host and path to the scp paste bridge.
  - `WindowHarness` talks to a `HarnessConnection` (`client`, `start()`, `close()`, `processID`); `HarnessProcess` is the one conformer today, and `realConnection` is the factory.
  - scopekit has `HarnessTransport` (the protocol) and the typed browse calls (`list-dir`, `conversation-history`, `list-folders`, `microspaces`).
- **The HTTP client is not in scopekit:** it is `HTTPHarnessTransport` in `../fx-isoscope/FXIsoscope/Harness/` (Foundation only; `@unchecked Sendable`).


## Start-or-find

- **The call:** one ssh run per window open (and per reconnect, below), in the same login-shell wrapper the local launches use, because a non-interactive ssh command's `PATH` lacks the user's (`fx-macroharness` is found the way MICA is):
  - `/usr/bin/ssh -T -o BatchMode=yes [-p PORT] DEST -- "$SHELL" -l -i -c 'exec fx-macroharness --listen --detach --root PATH'`
  - `PATH` is quoted with `SSHHost.quote` (the remote shell parses the whole line), never spliced raw.
  - `--idle-exit` is left to the default at first (inferred: an open window should not keep a remote harness alive for ever, and a reconnect re-runs start-or-find anyway).
- **Parse:** read stdout to the first line that is a JSON object with `format == "fx-macroharness-listen"`; check `version == 1` and `protocol`; take `port`, `token`, `root`, `host`.
  - **Risk (inferred):** `-i` makes the far zsh interactive, so a noisy `.zshrc` or `.zprofile` can print before the line. Skipping non-JSON lines is the cheap answer; whether `exec` under `-i` also prints job-control warnings on stderr is untested (stderr is kept and shown on failure, not parsed).
  - **Refusals:** a non-zero exit, no line, or a line with another `format` is "remote harness failed to start", with the captured stderr's tail. Distinct messages for the likely causes (inferred from ssh's text): host key or auth failure, `fx-macroharness: command not found` (the far Mac lacks it or is older than 1.109.0), a stdio harness already holding the root (maha: refused).
- **The token:**
  - held in memory only, in a struct owned by the window's far connection;
  - never written to the Keychain, `hosts.toml`, saved windows or any log (the ssh stderr and the state line are not logged whole; the token is dropped from anything that is);
  - gone with the window. A reopen runs start-or-find again, which prints the same token for a harness still running, so nothing needs saving (maha's doc: state in the far state dir; inferred that the token is stable across finds).
- **Timeouts:** the ssh run has its own deadline (15 s, inferred) and is cancelled on window close.


## The tunnel supervisor

- **One `ssh -N -L` per remote window** (so per remote macrospace):
  - `/usr/bin/ssh -N -T -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=4 -o BatchMode=yes [-p PORT] -L 127.0.0.1:LOCAL:127.0.0.1:FAR DEST`
  - `127.0.0.1` is written out on both sides: `localhost` may be `::1` on either end.
- **A free local port:** bind port 0 on `127.0.0.1`, read the port, close, pass it to ssh (inferred: a small race with other processes is accepted; `ExitOnForwardFailure` turns a lost race into a quick exit and a retry with a new port).
- **A type of its own** (`FarTunnel`, an actor in MacsModel or the app target; inferred name): owns the `Process`, the local port and an async stream of states (`starting`, `up(localPort)`, `down(reason)`).
  - **Up** is "the local port accepts a connection" (a connect probe), not "ssh started": with `ExitOnForwardFailure` ssh exits when the forward fails, but not before it has authenticated.
  - **Restart:** on ssh's exit (network change, sleep, `ServerAliveCountMax` reached), back off 1 s, 2 s, 4 s … to 30 s, reset after the tunnel has stayed up for a minute; stop for good on window close (terminate ssh; no orphan: the child's process group, as `HarnessProcess` does).
  - **Each restart re-runs start-or-find first** (the harness may have idled out or been stopped, which changes port and token): the supervisor's loop is start-or-find, then tunnel, then wait; the HTTP channel is told the new base URL and token.
  - **Not retried:** an auth failure or a missing `fx-macroharness` (the same failing call over and over); the window shows the reason and a Try Again.
- **Sleep and wake (inferred):** ssh dies or hangs; `ServerAliveInterval` ends it within about two minutes; also restart on `NSWorkspace.didWakeNotification` at once.
- **ssh itself:** the user's own config, keys and agent authenticate (as for the scp bridge); `BatchMode=yes` means a password or passphrase prompt fails fast instead of hanging a hidden process. A first-time host key is the usual failure: the error says to ssh to the host once in Terminal (inferred: `StrictHostKeyChecking` is left at the user's setting).


## The HTTP channel

- **Reuse isoscope's `HTTPHarnessTransport`: it serves almost as it is.** It has the stream, the ordered requests, the 401 and 404 refusals, the reconnect back-off (1 s to 15 s) and the stream idle timeout (45 s); it is Foundation-only and needs nothing from UIKit.
  - It lives in the wrong repo. Moving it to scopekit (additively, a minor) is the first step; isoscope then drops its copy on its own schedule. Its header already says it could move once a second HTTP client exists.
- **What it lacks for this (inferred from reading it):**
  - **A swappable target:** `baseURL` and `token` are fixed at init. A far restart changes both, so either the transport gains a `retarget(baseURL:token:)` or the window makes a new transport and rebinds the `HarnessClient`. The first is smaller; the client's session state survives it.
  - **Resume across a restart:** the transport resumes a dropped stream with `received=N` and the same `client` id. After a harness restart the old client id is unknown and the log is gone (`resumed: false`): the app has to re-attach its panes to the sessions the new harness lists, which isoscope does in its own `HarnessConnection` (not in the package) and macs would write again against `WindowHarness`. Moving that logic into scopekit with the transport is the better home (inferred; arch confirmed it moves into scopekit with the transport; scki owns scopekit).
  - **Local-only requests:** `share`, `unshare`, `add-folder` and `remove-folder` are refused far away; the UI greys them for a remote window (they are already greyed for the anonymous macrospace).
- **A `HarnessConnection` conformer** (inferred name `FarHarnessConnection`) next to `HarnessProcess`: `start()` runs start-or-find, brings the tunnel up and opens the transport; `close()` ends the transport and the tunnel; `processID` is nil (the ssh's pid, if the window wants one). `WindowHarness` needs no change for the channel itself; it already speaks `client`.
- **Reconnect states shown:** the window's existing harness-failure banner gets a "Reconnecting to HOST…" state, which clears on the stream's first event after a reconnect; sessions are kept by the remote harness for the grace period, so a short drop shows no lost work.


## Far paths

- **The shape of the change:** today `WindowHarness.root` is a `URL?` and the entry points take a local `URL`; the harness works in locations relative to the root, so the far form is the same location with no local URL behind it.
- **A `MacrospaceRoot` value** (inferred name): `.local(URL)` or `.far(SSHHost, path: String)`; `WindowHarness.root` and `AppModel`'s window-level root become it. `MicroSpace.Location` already has the shape for microspaces; reuse it rather than a second enum where a microspace is meant.
- **What takes it:**
  - `location(of: URL)` (which also handles the scratch folder special case) and `directory(ofLocation:)`: a remote window never has a `URL`, so each gets a far-path variant: `location(ofFarPath:)` is the far absolute path made relative to the root with `relative(_:to:)`, and nothing else changes in the locations it produces.
  - `canOpenEditor(of: URL)` asks `FileManager`; a remote window asks the harness instead (a `list-dir` of the parent, cached with the listing it already holds) or answers from the row's kind: the sidebar's rows come from `list-dir`, so the row knows it is a file. Inferred: no per-file stat call is needed.
  - `openEditor(of:)`, `openEditor(path:in:)` and `openForEditingPanel`: take `(microspace, relative path)` for a remote window; `store.microspace(id)?.url` is nil there, so they use the microspace's far location and `harness.location(of:)`'s far form.
  - `viewerPlace(of:)` (`AppModel+Viewers.swift`), `harnessPlace` (requires `.local(url)` now) and `harnessChannel`: the same far form.
  - `harnessRootChanged(to: URL)` and `installHarness` (`AppModel.swift:461` calls the first): they choose the connection by the root's kind.
  - `refresh()` is a local disk walk; for a remote window it uses the harness (`microspaces`, `list-folders`, `list-dir`) and builds `MicroSpace(host:path:)` values. Nothing reads the far disk directly. Watching for changes: the harness's own events if it sends them (inferred: not read; if there are none, a refresh on window focus and a manual Refresh).
- **What stays local:** Show in Finder, Open in Terminal, drag to Finder, and the scp paste bridge's local side; each is greyed for a far path (the "remote microspace" greying in the feature designs already says so).
- **Editing:** the far editor is scopekit's `EditorCore` over the harness's file requests (remote-editing steps 1 to 4 in the findings doc). This design only makes the entry points ready for a far location; it does not wait for `EditorCore` to be in the app (step 3 of that work, a separate request). Until then a far file opens read-only in the viewer (inferred: the viewer reads through the harness).
- **Saved windows:** a remote window saves its host id and path in the window state (not the token); `HostStore` resolves the host at launch. A host that is gone gives a window that says so.


## The UI to open a remote macrospace

- **The smallest first version: File › Open Remote Macrospace…** (the old per-macrospace open was a document, retired in v1.29.0; this is a menu item).
  - A sheet with a host picker (the registered hosts, plus Add Host…: name, destination, port, which `HostStore` and `SSHHost.problem` already serve) and a path field (absolute, or `~`/`~/…`, which the remote harness settles to its canonical root; the sheet says so).
  - Open starts start-or-find; the sheet shows the progress and the failure reasons above in place, so a wrong path or a missing harness is read where it was typed.
  - On success a new window opens with the remote macrospace, titled `NAME [HOST]` (the form `MicroSpace.title` already has), and the sheet closes.
  - **Recents:** the last few remote macrospaces in File › Open Recent, so a reconnect is one click (inferred: saved windows reopen at launch anyway, so recents is a later step).
- **Not in the first version:** browsing the far disk to pick a folder (`list-dir` needs a root: it is refused as `outside` before one is chosen; inferred, so the path is typed), reading `~/.ssh/config` for hosts, a remote window's stop-the-harness control (step 6).
- **A remote window's marks:** the host name in the title, a small network glyph on the sidebar's macrospace row, and the reconnecting state. The hosts' settings pane (rename, remove) is a later step.


## Steps

Each is shippable alone. The first two are not visible; the third is where it works.

- **1. scopekit: move the HTTP transport in** (the package's minor). Add `retarget`, move the re-attach after `resumed: false` with it, tests on a local loopback server. Isoscope switches later and may keep its copy meanwhile. Needs nothing from maha.
- **2. macs: start-or-find and the tunnel** (`FarHarness` start-or-find parsing, `FarTunnel`), as library code with unit tests: the line parser on good, noisy and refusing output; the port picker; the back-off; the ssh argument lists (no process needed). Opaque box tests of the real ssh need a far Mac: a hand check, with the human. **Status (19 Nov):** written on branch `far-start-or-find-tunnel-20261119` (`Sources/MacsModel/FarHarness.swift`, `FarTunnel.swift`; tests `FarHarnessTests`, `FarTunnelTests`), released in v1.149.0. Not wired then: the wake or network-change hook (`FarTunnel.restartNow()` is the entry point), and `stop()` can wait up to the 15 s start-or-find deadline (the caller's cancellation does not reach the one-shot run; only the deadline does, which now cancels it so `ProcessRunner` terminates the ssh).
- **3. macs: the far connection and the remote window, no UI:** `FarHarnessConnection`, the `MacrospaceRoot` change through `WindowHarness` and `AppModel`, `refresh()` through the harness; opened from a launch argument or `macs` URL for the first hand tests (inferred: `fx-macroscope://` already has a URL scheme). Sessions and shells work far; files open in the viewer. **Status (19 Nov):** written on the same branch over fx-scopekit 6.8.0 (`MacrospaceRoot`, `FarHarnessConnection`, the far `WindowHarness` and `AppModel`, `FarOpenRequest`; tests `MacrospaceRootTests`, `FarHarnessConnectionTests`, `FarWindowHarnessTests`, `FarOpenRequestTests`), released in v1.149.0. The sidebar is a flat list of the harness's microspaces. Left for later steps: far files in the viewer, conversation lists, the mail mover, sharing, saved remote windows, and the greying of local-only actions.
- **4. macs: File › Open Remote Macrospace…**, the sheet, recents, saved remote windows, the title and sidebar marks. **Status (19 Nov):** written on branch `far-ui-20261119` without building (`FarOpenForm`, `FarOpenSheet`, `FarLinkWords`, `FarLinkBanner`, `FarNetworkWatcher`; tests `FarOpenFormTests`, `FarLinkWordsTests`, `FarWindowModelTests`, `FarWindowManagerTests`), released in v1.150.0.
  - The sheet (⌥⌘O): a host picker with an inline Add Host, a typed path (absolute, or `~`/`~/…`, which the remote harness settles), and the recent remote macrospaces; the failure reasons show in the window's banner, not in the sheet (a failed link opens the window and says why there).
  - The link in the window: a banner above the detail column for connecting, reconnecting (with the reason and Try Now) and failed (with the reason and Try Again), and a network glyph on the root row, slashed when the link is down.
  - Saved remote windows come back at launch while their host is registered; a window whose host is gone is dropped from the list.
  - Greyed in a remote window: sharing, viewers, editors, and the Mailer row (replaced by the "mail isn't moved" row).
  - A wake from sleep or a network change calls `restartNow()` on a window whose link is reconnecting.
  - **Restore (19 Nov, released in 1.151.0):** a remote window's sidebar tab and folder state are saved and read back under its own key (`ssh:HOSTUUID:PATH`, never a local window's `local:PATH`), and so is its selection: the far microspace's absolute far path (and the conversation, once a far microspace has sessions). A far microspace has no sessions yet, so its sidebar row (`selectedTreeKey`) is the selection. The microspaces aren't known until the first listing, so the saved selection waits in `AppModel.pendingFarSelection` and is put back when that listing arrives (`applyPendingFarSelection`); until then the manager doesn't save the empty window's selection over it.
  - Not done: the sidebar tabs' own contents (a remote window shows its flat list in every tab; the chosen tab is kept for when they exist).
- **5. macs: far editing**, once `EditorCore` is in the app (remote-editing step 3, a separate request): the far editor on the entry points step 3 prepared.
- **6. The remote harness's stop in the UI** (over `--stop`): maha's step 6; a menu item and the idle-exit explained.
- **What maha must add first:** nothing for steps 1 to 4, if the state line's token is stable across finds and the harness answers `list-dir` for a root it holds (both inferred, to confirm). For step 5, whatever the findings doc's "What is missing" still lists.


## Open questions

- **Token stability:** does `--listen --detach` on a harness already running print the same token it started with? The design relies on it (no token on disk near-side).
- **Where the stdout noise goes:** does the far login shell's `-i` print on stdout before the state line on the human's far Macs? A hand check of the one command settles whether the line parser's skipping is enough, or whether maha should print the line with a marker prefix.
- **`~` in the root:** does `--root` take `~/proj`, or only an absolute path? Decides whether the sheet may accept `~`.
- **Change events:** does the harness push folder-change events to a client, or does a remote window poll? Decides how fresh the sidebar is.
- **Re-attach logic:** moving it into scopekit with the transport is the plan; is arch content that isoscope's copy stays until isoscope's own step?
- **UI:** is a typed path and File › Open Remote Macrospace… enough for a first version, or does the human want the host list and a folder picker from the start?
- **Idle exit:** the default 1800 s ends the remote harness half an hour after the last client goes. For an overnight remote window is that right, or should macs pass a longer `--idle-exit`? (Its sessions go with it.)
- **Sidebar tabs and selection restore for remote windows (step 4 follow-up):** a remote window's sidebar is the harness's flat list whatever the tab says, and its last selection is not restored at launch. Wanted later, with the far conversation lists.
- **Wake and network change:** step 4 wires `FarTunnel.restartNow()` to a wake and to a later satisfied network path, for a window whose link is already reconnecting. A tunnel that is up but dead (nothing has failed yet) is still found only when its ssh exits.
- **Replayed history after a re-attach (step 3 follow-up):** after a non-resumed stream open the handles are re-attached with `HarnessReattach`, and the harness replays each session's history, so a pane can show it twice. A later step decides how a pane drops or marks the replay.
