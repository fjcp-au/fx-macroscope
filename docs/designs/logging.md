# Logging

What FXMacroscope logs, where, and how its level is chosen (macs-19 and macs-20). The suite's scheme (the line, the files, the rotation, the levels) is fx-agents-arch's `docs/2026-12-05-better-logging-design.md`; this covers only MACS's part.


## Where it goes

- **The file:** `$XDG_STATE_HOME/fx-agents/logs/fx-macroscope/`, else `~/.local/state/fx-agents/logs/fx-macroscope/`
  - `current.log` links to the newest file; files older than 30 days are deleted
  - scopekit's `FXLog` writes it (`LogCenter`), pinned at 24.3.0
- **The unified log too:** each line is copied to `os_log`, subsystem `au.fjcp.fx-macroscope`, the logger's category as its category
  - debug and trace lines go there as private text
- **A file that can't be opened** is a note on stderr; the app carries on with no file


## Choosing the level

- **The order:** `--log-level LEVEL` (or `--log-level=LEVEL`), then the environment's `FX_LOG_LEVEL`, then the config key, then info
- **The key:** `log-level` in `[macroscope]`, read from the user-level files only (`~/.config/fx-agents/macrospace.toml` and `macrospace.local.toml`)
  - the app has one level for every window, so a macrospace's own files can't set it
  - a macrospace file may hold the key without error; the app ignores it there
  - a non-string value is a config error, like any bad `[macroscope]` key
- **Blank is unset:** an empty or blank value at any step passes to the next
- **An unknown level** stops the start: the error goes to stderr and an alert, then the app exits (code 64)
- **The code:** `AppLogLevel` (`Sources/MacsModel/AppLogLevel.swift`); `FXMacroscopeApp.startLogging()` runs it after the data check, before the app delegate
- **maha's level is its own:** `[macroharness] log-level`; MACS passes it none


## What it logs at info

- **Start and quit:** `FXMacroscope <version> started, level <level>`, and `FXMacroscope quitting` (then the log is flushed)
- **Windows:** `window opened: <name>` (category `window`)
- **fx-macroharness** (category `macroharness`, `Harness/WindowHarness.swift`):
  - started, with its macrospace and pid
  - **each agent start** (111251): `agent start: location <loc> conversation <id> cwd <dir|-> home <dir|->`, with ` file` for a file agent; a resumed agent logs `home -` by design (it keeps the home its conversation saved)
  - its end when MACS asked for it (a shut-down, or a refused protocol)
  - **an unexpected exit, at error:** its exit code (or killed by a signal), then its stderr's last lines, each on a line of its own (`WindowHarness.unexpectedExit`)
- **Agent rows** (category `agent-rows`, debug; 142506, `App/AppModel+NavTree.swift`, `AppModel+HarnessMail.swift`):
  - **an agent node left with no row:** `agent node <key> has no row (session <id|none>)`
  - **an agent row with no node:** `an agent row has no node, not drawn: session <id>, package <path|none>`
  - **a running session waiting for its node:** `agent session <id> has no row yet in <microspace>: waits for its node`
- **Memory, once a minute** (category `memory`, `App/MemoryLog.swift`; 115728): `footprint <MB>; harness lines <n>, main hops <n>`
  - the footprint is the process's `phys_footprint`, what Activity Monitor's Memory column shows
  - the lines and hops are every harness's since launch (`HarnessTraffic.all`), so growth can be set beside the traffic
- **Viewer panels** (category `viewer-panel`, `Views/ViewerViews.swift`, `ViewerPanelSummary`; 070947):
  - **every 10 minutes**, one line per open markdown or web panel: file, revision, last seq, redraws, last reading drawn
  - **at debug,** each redraw: file, reading, seq
  - a freeze shows as readings taken but not drawn
- **Pane observation** (category `pane`, `paneObserve`): `pane observation ended: torn down: <file>`, for a viewer panel only
- **Warnings:** a notification not authorised or refused, an audit refusal, a bad window colour


## The categories

- Every logger is `FXLog.Logger(category:)`; no `os.Logger` is left
  - write `FXLog.Logger` in full where `os` is imported too
- **Contents only at debug:** message text, a notification's user info and the like are logged at debug or trace, never above


## Tests

- `AppLogLevelTests`: the order, blank as unset, an unknown level, a missing flag value, the user files and the macrospace's
- `HarnessExitLogTests`: the unexpected-exit line, with and without stderr
