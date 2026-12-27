# fx-macroscope

<img src="docs/images/logo.svg" alt="macroscope logo" width="128">

The human's minimal multi-agent manager


## Conventions for paths to files and directories

- A  leading  '/'  in a path always means the **filesystem root** (aka 'FS root')
- A  leading  '$/' in a path always means the **workspace root**  (aka 'WS root', i.e. the parent directory of the README file)

- A  trailing '/' in a path always means a directory
- No trailing '/' in a path always means a file

- See the instructions for AI agents for examples


## Instructions for AI agents

- See `$/.microspace/AGENTS.md`


## Detailed documentation

- See `$/docs/`
- **[Functional design](docs/functional-design.md):** what MACS does: the core concepts, and links to each feature's design in `docs/designs/`
- **[Technical design](docs/technical-design.md):** how MACS is built: the stack, the naming and the build, and the same links
- The backlog (what's open — bugs, decisions, hand checks, ideas, tooling) is the suite-wide one in fx-agents-arch's `docs/product-backlog/` (since 5 Nov); MACS's items are titled `[macs]`. To add an item or change one, macromail `arch` a title and a description, and arch files it.
- `$/docs/feedback-log.md` is the log of daily-use feedback and how each report was resolved.
- `$/docs/z-archive/` holds retired documents (shipped plans, resolved reviews, the old status history) — history, not pointers.
- Agent sessions, shells and the mail mover run through fx-macroharness, one per window (the only local path since v1.34.0; remote microspaces and ones outside the macrospace still run directly), and the window is shared with the phone through it (Share Macrospace…, ⌥⌘P; the app's own publish server went in v1.34.0): see `$/docs/designs/harness.md`, and fx-scopekit's `MacroHarness` (`../fx-scopekit`, the harness protocol's client). Through it the phone also gets the Mac's notifications (fx-macroharness 1.2.0, over APNs), and a session on screen on either one notifies on neither: see `$/docs/designs/notifications-and-approvals.md`.
- Viewers (v1.31.0, checked against the real harness in v1.31.1): where the window's harness offers them, a file of a microspace shows read-only in the content columns (PDF, images, SVG, HTML, Markdown, anything else through Quick Look), kept current as it changes; see `$/docs/designs/viewers-and-editors.md`.
- Several windows: File › Open in New Window shows an agent or a file alone in a macrospace window of its own, and a column header's drag moves it to another window (sub windows, from v1.32.0, went in macs-32); see `$/docs/designs/several-windows.md`.
- Mail needs fx-macromail 0.6.0 or later: a microspace's mail recipient follows the conversation the human last started, until he nominates one (Receive Mail), which sticks until he nominates another, unticks it or stops it; see `$/docs/designs/macromail.md`.
- Starting the next five-hour window (v1.116.0): FXMacroscope runs `fx-microharness --start-window` when the subscription's window resets, on launch and on wake, so no idle time is lost; the switch is `[usage] start-window` in the user's MICA config (off by default), and the gauge reads "free since HH:MM" meanwhile. See `docs/designs/usage-and-account.md`.
- Built on fx-scopekit 25.5.0 (pinned `exact:` in `Package.swift`). Fresh install, no migrations (fx-agents-arch's `docs/fresh-install-design.md`): there is no `hosts.json` import; `fx-macroscope --check-data` and `macs --check-data` print what the current version can't read as JSON lines (`{"path","reason"}`; exit 0 none, 1 findings) and change nothing, and the app refuses to start on a finding, pointing at the installer. Restart and Stop Agent on a file session work mid-turn where the harness offers them.
- `$/docs/hard-won-knowledge.md` is the running log of empirically-established facts — consult it before re-debugging sandbox, SwiftPM, or toolchain mysteries.
