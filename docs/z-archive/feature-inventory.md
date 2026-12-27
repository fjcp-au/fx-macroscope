# MACS (fx-macroscope) — feature inventory

The app's full functional surface, one point per bullet. Current as of v1.14.0 (the iPhone app); keep it in sync when features ship.


## Foundations

- Native macOS app (SwiftUI + AppKit) that supervises MICA (`fx-microagent`) coding-agent sessions in terminal panes
- A "microspace" is any directory containing `.fx-microagent/` — the same marker rule MICA uses
- Pure model core (`MicroSpaceStore`) kept separate from UI and terminal code — fully unit-testable
- Terminal library sits behind a protocol seam (`TerminalPane`) — SwiftTerm today, swappable for libghostty
- XDG data layout: `~/.config` / `~/.cache` / `~/.local/state` under `fx-macroscope/`; nothing in `~/Library/Application Support`


## Sessions and terminal panes

- Two session kinds per microspace: a MICA agent, or a plain interactive zsh
- MICA launches through a login zsh `exec`; the conversation ID rides zsh's `$1`, never script text (prompt-injection safe)
- Row states read MICA's title icon: Working / Waiting for you / Needs approval / Paused — plus starting, running, exited, failed
- Activity emoji stripped from displayed titles; unrecognised titles (shells, custom text) pass through
- Conversation ID comes from MICA's OSC 775 announcement (authoritative); the last-word title parse is only a fallback for older MICAs
- OSC 777 captures MICA's own notification text — the row (and phone) say *what* MICA is waiting for, not just "waiting"
- Shell sessions: the ZDOTDIR shim's `preexec` emits OSC 133;B (row reads Working), the next OSC 7 prompt clears it
- Manual rename of a shell row (context menu › Rename…) overrides its title; blank clears it; persists in macrospaces. MICA sessions have no Rename… (v1.19.3: MICA names itself); Clear Custom Title still appears on a MICA row carrying a name saved before then
- Restart in place: same row, ordinal and place, resuming the conversation by ID; live rows are asked first (wording by activity); the screen tail replays as history (the pane's emulator is reset first, so the dead screen doesn't stack)
- 50,000-line scrollback per pane (sessions live for days)
- Clipboard-read guard: OSC 52 clipboard *reads* denied; writes and ⌘V paste unaffected
- Shell cwd reporting: a generated ZDOTDIR shim emits OSC 7 while preserving the user's own zsh config (env/zprofile/zshrc all sourced, XDG-aware)
- `xterm-256color` / truecolor environment; output activity throttled into occasional signals


## Protocol instances (v1.15.0, MICA over its JSONL protocol; v1.21.0, the flag-free core)

- Every new MICA session is a protocol session (v1.19.3): File › New Agent Session (⌘T; v1.19.4: was New Session Tab), the microspace's `+` button (v1.19.2: was a terminal session), the microspace's context menu › New Agent Session (v1.19.4: was New Session), the first session of a newly opened microspace and a `macs` handoff (both terminal sessions until v1.19.3): MICA (1.46.0 or later — the protocol core, no invocation flags since v1.21.0; 1.40.0–1.45 ran `fx-microagent --jsonl`) speaks its JSONL protocol, version 1, and MACS draws a native transcript instead of a terminal. The context menu's other items are New Shell and Close Microspace (v1.19.2: the terminal-MICA item went; type `mica` in a shell for MICA's own TUI)
- The transcript: your messages (tinted, `›`), MICA's answers, its notices, tool calls (name and first argument line, red for approval-needing calls; click for the full arguments and log lines), progress lines completed in place, `$`/`$$` lines with streamed output, MICA's stderr, and a note when MICA never spoke the protocol (a version mismatch either way) or speaks a newer protocol version
- The composer: Return sends at MICA's prompt, ⌥Return adds a line; the context fill and provider underneath; Stop (Esc) interrupts a turn. Slash commands and `$` lines go through as typed. Unsent text survives switching to another session and back (v1.19.4; kept in memory on the pane, not across a quit)
- Approval card: the command, Show Details (the full arguments), an optional comment, Deny (Esc), Approve (⌘Return), Approve for 5 Minutes
- Question card: MICA's question, a multi-line answer (⌘Return sends), Withdraw (interrupts)
- Rows, states, attention, notifications, Dock badge and the phone work as for terminal instances: the pane reports an activity icon and the conversation as a title (🛑 and ❓ from the open approval or question, since JSONL titles say only idle or working), and the notification text in MICA's own words (`approve? <command>`, `question: <text>`)
- The phone: Send, Approve, Reject and Esc/⌃C reach the open gate (an interrupt at MICA's idle prompt is dropped, since it would end the session); the screen view is the transcript as text
- No way to switch a row between protocol and terminal (v1.19.3: Reopen as Protocol/Terminal Session went). MICA's own TUI runs in a shell tab: type `mica`. A macrospace saved with terminal MICA sessions still restores them as terminals
- A row's context menu ends with Close Session, the same words as File › Close Session (⌘W), for agent and shell sessions alike (v1.19.2 renamed both Close Tab; v1.19.4 back to Close Session, the human's terminology). File › New Shell Session (⌥⌘T) and the microspace's context menu › New Shell Session were New Shell Tab and New Shell until v1.19.4
- Macrospaces save each session's kind (`renderers`); an older MACS reopens protocol instances as terminals
- Remote protocol instances run over `ssh -T -o BatchMode=yes`: no pane for ssh's prompts, so an untrusted host key fails at once with ssh's message (open a terminal instance on the host once to accept it)
- `$` and `$$` run on MICA's own host, local or remote, their output streamed into the transcript; Stop kills a running one (exit 130)
- Closing a protocol instance closes MICA's stdin: it cuts any turn short, saves and exits (SIGTERM after three seconds only as a backstop)


## Windows and the document model

- Each window *is* a macrospace document: name in the title bar, edited dot on the close button, Save (⌘S) / Save As (⇧⌘S)
- Dirty means composition only: add/close/reorder microspaces or instances, or open a different file — a shell's `cd` counts (its directory is saved); selection, renames and output don't
- Close/quit with unsaved edits asks "Save changes…?" — Save / Cancel / Delete Changes
- Multiple windows (⌥⌘N), Dock-click reopens a fresh window, app stays running when the last window closes
- A microspace lives in at most one window: `macs B` or a reopen comes forward and selects instead of duplicating
- Closing a window or quitting with live sessions asks once per window, then once for quit — never stacked dialogs
- Row-level close confirms: Close Instance / Close MicroSpace ask when a session is live; exited ones close silently
- File-menu enable/disable tracks the key window live via a published plain-value `MenuState`
- An unwatched instance that starts waiting posts a macOS notification and badges the Dock; the click routes to the right window and instance; permission requested on first use


## Macrospaces (saved layouts)

- A `.macrospace` file (JSON, kept anywhere) records window grouping, microspace order and paths (local or remote), session kinds/counts, and selection
- Per session it also records: conversation ID, working directory, a screen tail (visible screen + ~200 scrollback lines), and any custom title. The tail replays through the pane's DISPLAY channel (emulator only — never keystrokes to the session; v1.12.2 fixed exactly that mistake)
- Restores via File › Open (⌘⇧O), Finder double-click, or `macs file.macrospace`
- Opening dedupes: already-open microspaces come forward; an empty window adopts the file; missing paths are skipped (all-missing alerts, no changes)
- v1 files (`.macro-space` spelling) read through a bridge, never written; re-saving converts them to v2


## Opening and the CLI

- `macs <path>` with modes `auto | microspace | ws | shell | sh | macrospace | ms`, auto-detected by marker or extension
- Relative paths work; `macs <dir>:<conversation>` resumes or names the conversation
- Errors are loud in the terminal — the shim mirrors the app's resolver rules
- `fx-macroscope://open?path=…&as=…&conversation=…` URL scheme serves scripts, Finder and older shims
- A standing parity test execs the shim and diffs every mode against the resolver (found two real bugs on its first run)


## Remote microspaces (SSH)

- Hosts registered by hand — the app never reads `~/.ssh/*` (the human's rule); auth is whatever SSH already has
- Remote folder browser: one `ssh` exec per listing via a fixed POSIX `sh` script; stale navigations superseded
- Sessions in a remote microspace run through `ssh -tt`; panes behave identically to local ones
- "Install cwd Hook…" appends a versioned OSC 7 + 133 hook to the host's `~/.zshrc` (backs up first, re-run is a no-op, v1 hosts upgrade); remote shells then report cwd and Working
- Remote microspaces save by destination and resolve against registered hosts on open
- Remote launches export `FX_MACS_CLIENT_HOST` so newer MICA can state where the human is (MICA-side rendering still pending)


## Publish to phone (JSON API for the iPhone app)

- Per-window publish toggle; several windows can be published at once (v1.14), all behind one pairing; HTTP/1.1 server in-app on Network.framework; port required from `config.toml` `[publish]`
- Pairing via QR code (Core Image) or a typeable `.local` URL; one token per Mac, kept in the Keychain, so the URL survives relaunch (a v1.13 per-window pairing carries over)
- `/spaces` lists every published macrospace (`/state`, which served one, was retired in v1.19.1)
- Token presented as `?t=` or `Authorization: Bearer`, compared in constant time; request-size caps and early token checks (v1.12.0)
- JSON only: no HTML is served (`/` is a 404). The web dashboard (v1.2–v1.18) was retired in v1.19.0; the iPhone app is the client
- Rotate Token invalidates the old URL for every published window; Stop Publishing unpublishes this window, and the server closes with the last one (the phone's next poll 404s)
- Plaintext HTTP by design for LAN/Tailscale; HTTPS and moving the token out of the URL are backlog


## iPhone app (v1.14, `iOS/`)

- Same name and icon; pairs by scanning the Mac's publish QR in-app (VisionKit) or pasting the link; the token goes to the iOS Keychain
- Several Macs can be paired; re-scanning a Mac's QR after a token rotation updates its pairing
- Main screen: the current macrospace as the Mac's sidebar shows it — a collapsible section per microspace, a row per instance (state dot, title, state words or MICA's note, time since output, unseen dot)
- Swipe a row asking for approval to Approve (leading) or Reject (trailing)
- Macrospace switcher after Safari's tabs: a grid of cards, each a miniature of a macrospace's sidebar, grouped by Mac; badge for waiting instances
- Instance screen: the pane's last 400 lines, wrapped to the phone (toggle), adjustable font size, copy; Approve/Reject when asked, a reply field, and keys a phone lacks (esc, Return, ↑, ↓, Tab, ⌃C with a confirm)
- Protocol instances (v1.16.0) open as a transcript, as on the Mac: messages, answers, notices, expandable tool calls, `$` output; an approval card (Deny, Approve, Approve for 5 Minutes, comment, details), a question card (answer, Withdraw), or the composer with Stop; text size and Copy Transcript
- Polls every Mac every 2 s and the open terminal every 1.5 s, in the foreground only; haptics for sends and for something new waiting


## Configuration and stored data

- `~/.config/fx-macroscope/config.toml` holds the `[publish]` port; missing/unusable config warns at startup and the app runs with publishing off
- Every MICA instance runs `fx-microagent`, found on the login shell's `PATH`. v1.14.1 retired v1.13.0's Python/Rust switch: there is one MICA now and its `-r` suffix is gone. A leftover `[micro-agent] use-rust-mica` in `config.toml` or `use-rust-mica` in `hosts.toml` is ignored, and the next host save drops it.
- Registered SSH hosts live in `~/.config/fx-macroscope/hosts.toml` (v1.13.0; migrated once from the state dir's `hosts.json`), saved after every change, never fatal when absent; an unreadable file warns at launch and is never overwritten
- The publish token persists in the login Keychain (service `au.fjcp.fx-macroscope.publish`, account `mac` since v1.14), with legacy-account migration


## Developer tooling (repo)

- `scripts/make-app`: builds, signs (real identity, ad-hoc fallback), stages-then-swaps the bundle, refuses to rebuild a running one
- App icon is an Icon Composer `.icon` (Liquid Glass layers), compiled by `make-app` with Xcode's `actool` into `Assets.car`
- `scripts/install-cli`: installs the `macs` shim (the one-time v1.6→v1.7 migration script was deleted in v1.19.1, every machine having migrated)
- Safe scripts (host-side, the human-curated): `git-push` (main and `v*` tags only, no force), `install-app`, `swift-test` (runs PTY-gated tests, prints failure lines first)
- Menu-probe instrumentation (`FX_MACROSCOPE_MENU_PROBE`) for the double-click file-open bug
