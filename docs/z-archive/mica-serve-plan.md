# Plan: MICA sessions over the JSONL protocol

Status: shipped in v1.15.0 (17 Oct), phases 0–6, and moved onto MICA 1.40.0's `--jsonl` mode (protocol v1) the same day. Waiting on the human's hand checks (`product-backlog.md`, "Hand checks" — item 26 there). The plan below is kept as written, except that the flag is `--jsonl` throughout; "As built" at the end records where the build went another way, and what MICA 1.40.0 changed. (MICA 1.46.0 later made the protocol the core's only mode — no flags at all — and MACS followed in v1.21.0: `docs/mica-1.46-plan.md`. The invocation below reads `fx-microagent` bare today, and a `$`/`$$` line is answered by a `shell` gate with `eof`.)

MICA v1.39.0 gained a JSONL mode, `--serve`; MICA 1.40.0 renamed it `--jsonl` and froze it as protocol v1 (the spec is `docs/protocol.md` in the fx-microagent repo). MICA is now the Rust build only: the Python MICA is retired, and the Rust binary has dropped its `-r` suffix, so it is plain `fx-microagent`. With `--jsonl`, MICA reads and writes one JSON object per line on stdin and stdout instead of drawing a terminal. MACS will offer it as a second way to open a MICA session, a **protocol instance**, alongside today's terminal pane. The terminal stays the default, and both kinds live side by side in the same microspace.

What MACS needed from MICA is in the fx-microagent repo, `docs/macs-requirements.md` (M1–M5, S1–S2, C1–C2). MICA 1.40.0 delivered M1–M5 and S1; S2 (history on resume), C1 (streaming answer text) and C2 (tool results) are not built yet. The phases below were written before that, and say what they did meanwhile.


## Why

Today MACS learns what MICA is doing by watching a terminal:

- the title's leading icon (`TitleActivity`);
- OSC 775 for the conversation id;
- OSC 777 for the notification text.

The phone gets the pane's screen as text, and "approve" types `y` and Return into the PTY. All of that works, but it's inferred. The protocol states it outright:

- `title.activity` says what MICA is doing;
- the `approve`, `reply` and `prompt` gates say exactly what it is waiting for;
- `conversation-changed` gives the conversation id;
- answers, notices and tool calls arrive as separate, typed events.

That makes a native transcript view possible, along with real approve and deny buttons and an exact phone API.


## The shape: a pane that isn't a terminal

Everything outside `Terminal/` already talks to sessions through `TerminalPane`: `start`, `send`, `display`, `reset`, `terminate` and `onEvent`. A protocol instance is a second implementation of it, **`ProtocolPane`**. That keeps all the existing plumbing working as it is: rows, restart in place, close guards, macrospace save, attention, the Dock badge and publishing. The work stays in new files.

```
AppModel ── panes[id] ──► SwiftTermPane   (terminal: PTY + SwiftTerm view)
                     └──► ProtocolPane    (protocol: MicaSession + SwiftUI transcript)
                              │
                              ├─ MicaSession: Process, stdin/stdout/stderr pipes, line framing
                              ├─ Transcript: @Observable list of entries + the open gate
                              └─ TranscriptView (NSHostingView): entries, gate cards, composer
```

New pieces:

- **`Packages/MicaProtocol`** is a SwiftPM package (Foundation only, macOS 15 and iOS 18), like `MacsRemoteAPI`. It holds:
  - Codable mirrors of `mica-protocol::ui_events`: `MicaEvent`, `GateRequest`, `GateReply` and the enums.
  - An `.unknown` case wherever the type tag isn't recognised, matching MICA's additive rule.
  - `LineFramer`, which splits a byte stream into lines without breaking UTF-8 sequences across reads.

  It's a package rather than app code so the iPhone app could use it later.
- **`Sources/fx-macroscope/Mica/MicaSession.swift`** owns the process:
  - It starts `Process` with three pipes. stdout is read on a background queue, decoded, and delivered on the main actor.
  - stderr goes to the transcript as dim diagnostic lines.
  - Outbound messages go through `reply(_:)`, `submit(_:)`, `interrupt()` and `quit()`.
  - It reports `exited(code)` and `failedToStart`.
- **`Transcript.swift`** is the `@Observable` model the view draws:
  - **Entries:**
    - the human's own submissions;
    - answers;
    - notices (harness or plain);
    - tool calls, with their attention;
    - progress lines, completed in place;
    - `$` and `$$` commands, with live output;
    - stderr lines.
  - **State:** the open gate, if any; the context percentage and provider from the last `prompt`; the activity.
  - **Capped at 5,000 entries,** the way scrollback is capped.
- **`TranscriptView.swift`** is the SwiftUI view. See "The window" below.
- **`ProtocolPane.swift`** glues these into `TerminalPane` and translates in both directions. See "Mapping" below.


## Opening one: the option

- **File › New Instance (⌘T)** is unchanged: a terminal instance.
- **File › New Protocol Instance (⌥⌘T)** is new, and is also in the microspace header's context menu. It needs a MICA microspace (not a plain-shell entry) and is disabled otherwise.
- **Restart** keeps an instance's kind. A context-menu item, **Reopen as Protocol Instance / Reopen as Terminal Instance**, restarts it the other way, resuming the same conversation. This is the easy way to compare the two on a real conversation.
- **Macrospace save** records the kind per instance in a new parallel array, `renderers`, in which `null` means terminal. The format stays at version 2. An older MACS ignores the key and reopens everything as terminals, which is harmless.
- **Every instance runs `fx-microagent`.** There's only one MICA now, so phase 0 removes v1.13.0's Python/Rust switch.
- **No config default yet.** Choosing per open is what the human asked for. A `[micro-agent] default-renderer` key can come once protocol instances have earned it.


## Launching

- **Local:** `/bin/zsh -l -c 'exec fx-microagent --jsonl "$1"' zsh <conversation>`, run in the microspace with the same environment as a terminal instance (`terminalEnvironment`). It's a login shell, not interactive: `-i` without a TTY makes zsh complain about job control, and `.zshrc` output such as an instant prompt would land on stdout. `PATH` comes from `.zprofile`, which is where the CI stand-in already puts it.
- **Remote:** `ssh -T -o BatchMode=yes …`, with the same `cd` and login-shell command as today, `--jsonl` added, and `FX_MACS_CLIENT_HOST` carried as now.
  - There is no pane for ssh's own prompts, so `BatchMode=yes` makes a host-key or passphrase prompt fail fast instead of hanging.
  - The transcript then shows ssh's stderr and a hint: "Open a terminal instance on this host once to accept its key."
- **Stray stdout text.** A line that doesn't parse as JSON becomes a plain notice with ANSI codes stripped. MICA 1.40.0's stdout is protocol only (M1), so this now covers only a dotfile that prints to stdout.
- **An older MICA.** If `--jsonl` isn't supported, MICA exits with a usage error (exit 2) before any JSON appears. The row reads Exited, and the transcript says: "This MICA has no JSONL mode: protocol instances need fx-microagent 1.40.0 or later."


## Mapping

**Protocol → MACS** (`ProtocolPane` emits the same `TerminalEvent`s a terminal pane does, plus one new one):

| Protocol                                                      | MACS                                                                                                                                                                                                                                                                                              |
| ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| any line                                                      | `.output` (activity, throttled as today)                                                                                                                                                                                                                                                          |
| `title {activity}`                                            | new `TerminalEvent.activityChanged(TitleActivity)`: working→`.working`, idle and question→`.waiting`, approval→`.approval`, away→`.paused`. `Instance` gets `reportedActivity`, which `activity` prefers over parsing the title, so `becameWaiting`, attention and the Dock badge work unchanged. |
| `conversation-changed {id}`                                   | `.conversationChanged(id)`, the same as OSC 775                                                                                                                                                                                                                                                   |
| `prompt`                                                      | its `conversation` field is the current conversation (`time` carries the same, for older clients). The composer turns on, showing the context percentage and provider.                                                                                                                            |
| `approve {command, detail}`                                   | an approval card; `lastNotification` = the command                                                                                                                                                                                                                                                |
| `reply {request}`                                             | an answer card; `lastNotification` = the request                                                                                                                                                                                                                                                  |
| `shell-started`, `shell-output`, `shell-done` (M3)            | a shell entry: `$ command` with its output streaming in (ANSI stripped) and the exit code when it isn't 0. Stop sends `interrupt`, which kills it. MICA runs `$` and `$$` on its own host (the human, 17 Oct), so local and remote are the same to MACS.                                          |
| `answer`, `notice`, `tool-banner`, `progress`/`progress-done` | transcript entries                                                                                                                                                                                                                                                                                |
| `activity-event`                                              | kept, but folded into a collapsed "Activity" disclosure under the tool call it follows                                                                                                                                                                                                            |
| `thinking-dot`, `blank-line`                                  | none: the working spinner covers the first, and the transcript's own spacing the second                                                                                                                                                                                                           |
| process exit                                                  | `.exited(code)`                                                                                                                                                                                                                                                                                   |

`AttentionNotifier` posts the same notifications as today. Their text comes from `lastNotification`, which is now the gate's own text rather than the OSC 777 body.

**MACS → protocol** (`ProtocolPane.send(_:)` decodes keystrokes, so the phone and anything else that types still work):

| Input                    | Gate             | Sent                                                |
| ------------------------ | ---------------- | --------------------------------------------------- |
| text ending in Return    | `prompt`         | `{"type":"line","text":…}`                          |
| text ending in Return    | `reply`          | `{"type":"answer","text":…}`                        |
| `y` / `n` / `5` + Return | `approve`        | `{"type":"decision","answer":"y"}` (and so on)      |
| Esc or ⌃C                | any, or mid-turn | `interrupt`                                         |
| anything else            | any              | dropped; keystrokes mean nothing without a terminal |

`display(_:)`, the scrollback replay, adds the saved tail as one dimmed "earlier in this conversation" entry. `reset()` clears the transcript. `terminate()` closes MICA's stdin, which ends the session promptly, mid-turn too (M4), with SIGTERM after a grace only as a backstop.


## The window

The instance shows a native transcript instead of a terminal:

- **Answers** are full-width text, in a monospaced font for now (MICA aligns its tables for monospace). Markdown rendering is a later step.
- **The human's submissions** are set off with a tinted background and a `›` marker.
- **Notices** are small and secondary; the harness voice gets the green MICA already uses.
- **Tool calls** are compact rows: name and first argument line, with the full arguments one click away. Attention `stop` is red and `warn` is orange.
- **The approval card** is pinned above the composer and shows the command and a **Show Details** disclosure (`detail`). Its buttons are **Deny** (Esc), **Approve** (⌘Return) and **Approve for 5 Minutes**, plus an optional comment field that rides along as `y: comment`.
- **The answer card** shows MICA's question and a multi-line field. ⌘Return sends.
- **The composer** sits at the bottom and is multi-line: Return sends, ⇧Return adds a newline. While MICA works, a **Stop** button replaces Send and sends `interrupt`.
- **Slash commands** are typed as usual and go through as a `line`. Their replies arrive as notices.
- **Selection:** select-all and copy work across the transcript.
- **Keyboard:** a protocol instance takes focus like a terminal pane does.


## Phone and remote API

Most of this needs no API change:

- **`/screen`** returns the transcript as plain text, which means generalising `paneScreenText` to a `screenText()` requirement on `TerminalPane`.
- **`/send` and `/approve`** go through `send(_:)`, so the mapping above handles them.
- **Approve and Reject** on the phone become a real `decision` instead of keystrokes.
- **One new optional field.** `RemoteInstance.gate` tells the phone which gate is open and its text, so it can show "Approve `git push`?" exactly instead of scraping. It's additive to `MacsRemoteAPI`, so older apps ignore it.


## Phases

Each phase ships on its own and keeps the full test suite green.

0. **Retire the MICA switch.** MICA's `-r` binary is gone, so `use-rust-mica = true` (or a host's "Use Rust MICA" toggle) now launches a command that doesn't exist.
   - Remove `MicroAgentBuild`, the config key and the host toggle, and always run `fx-microagent`.
   - Old `config.toml` and `hosts.toml` files that still carry `use-rust-mica` keep loading; the key is ignored.
   - A patch release, v1.14.1, ahead of the rest.
1. **The protocol package.** `Packages/MicaProtocol`: types, decoding of unknown types, `LineFramer`, and fixture tests. The fixtures come from MICA's own tests for now (M5 later). Nothing in the app changes.
2. **`MicaSession`.** Process, pipes, framing, stderr, exit, and interrupt and quit.
   - **Tests:** a stand-in `fx-microagent` script in `Tests/Fixtures`. It speaks the protocol from a script and records what it receives. The tests cover a turn, each gate, a non-JSON startup line, an old MICA's usage error, EOF, and SIGTERM after the grace period.
   - **Host test:** the real `fx-microagent --jsonl`, gated like the SSH host tests and required in CI once CI installs MICA.
3. **`ProtocolPane`, the transcript and the option.**
   - The menu items, `Instance` kind tracking, the `renderers` save field, the new activity event, and Reopen as Protocol/Terminal.
   - Local microspaces only.
   - Tests through the fake pane factory, as today.
4. **Gates and keyboard.** The cards, the composer, Stop, the `$`/`$$` entries (M3), attention and notifications from gates, and the `send(_:)` decoder for the phone. iPhone: the `gate` field and exact approve text.
5. **Remote.** `ssh -T` with BatchMode, and the host-key hint. `$` and `$$` need nothing extra: MICA runs them on its host.
6. **Docs and release.** The feature inventory, technical design, a status hand-check item and the iOS spec, released as v1.15.0.


## Testing

- **Package:** decode every fixture line; round-trip each reply; unknown types; framing across split UTF-8 and partial lines.
- **Session:** the stand-in script covers the lifecycle, gates, interrupt (at a gate and mid-turn), EOF, stderr, and a usage-error exit.
- **Model:** `ProtocolPane` → events → `Instance` state, attention, `lastNotification`, and macrospace save and restore of `renderers` (an old file opens as terminals).
- **UI:** XCUITest isn't set up for the Mac app; the transcript view is checked by hand (a status item), as the terminal is.
- **iPhone:** a demo scenario for an instance with an open approve gate, plus UI tests that the exact text shows.


## Risks

- **Dotfiles printing to stdout.** This is handled as notices, but a chatty `.zprofile` would clutter every transcript. The launch can't fix it; the hint is to guard prints with `[[ -t 1 ]]`.
- **Interactive `$` commands** (`$vim`, `$top`) can't work without a terminal. MICA runs escapes with stdin closed (M3), so they end at once rather than hang; terminal instances remain the place for them.
- **Protocol drift.** MICA's own fixture file (M5) is copied into the package's tests, and MICA's unknown-skipping rule tolerates additions in both directions. Refresh the copy when MICA adds to the protocol.
- **Two renderers to maintain.** The terminal stays until protocol instances have had real daily use. Then it's the human's call whether the protocol becomes the default.


## To talk through

- **Menu shape:** ⌥⌘T and a separate item, versus one New Instance item with a protocol checkbox in a sheet. I recommend the separate item, because it is faster and the shortcut is free.
- **The transcript's look:** plain monospaced first, Markdown later. Is that the order you'd want?


## As built (17 Oct)

All of phases 0–5 landed together; docs are phase 6. Where the build differs from the plan above:

- **More in the package.** `Packages/MicaProtocol` holds `MicaSession` (macOS and Linux) and the transcript model (`MicaTranscript`) as well as the wire types, so the whole protocol side — gates, replies, keystrokes, the process lifecycle — is tested on Linux too, with a stand-in MICA through real pipes. The app keeps only `ProtocolPane` and `TranscriptView`.
- **No new activity event.** Instead of `TerminalEvent.activityChanged`, `ProtocolPane` reports a title in MICA's own icon vocabulary (`⏳ <conversation>`), which `TitleActivity`, `Instance.title`, attention and the phone already read. No `Instance.reportedActivity` was needed.
- **No `RemoteInstance.gate` field.** The pane's gate notification (`approve? <command>`, `question: <text>`) already reaches the phone as the instance's note, so the iPhone app and the API are unchanged.
- **`zsh -i` kept.** The plan dropped `-i` for protocol launches; the build keeps it so MICA is found exactly as a terminal instance finds it (PATH set in `.zshrc` included). Stray `.zshrc` output is shown as text, never mistaken for protocol.
- **⌥Return for a new line**, the macOS text-field convention, not ⇧Return.
- **No MACS-side `$` runner** (the human chose MICA-side M3).
- **Interrupts at the idle prompt are dropped.** In protocol v1 an interrupt at the prompt ends the session, so Esc/⌃C from the phone at the prompt does nothing; mid-turn, during a `$` command and at an approval or question it interrupts.
- **`terminate()` grace is three seconds**, inside the restart watchdog's five.


## MICA 1.40.0 (17 Oct)

MICA 1.40.0 shipped JSONL mode as protocol v1 (`docs/protocol.md` there) with M1–M5 and S1. What changed in MACS:

- **The flag is `--jsonl`**, not `--serve`, locally and over ssh.
- **Fixtures:** the package's tests use a copy of MICA's `docs/protocol-fixtures.jsonl`: every catalog line must decode to a known type, every inbound line must be exactly what MACS writes, and the recorded session replays through the transcript.
- **`hello`** is the first line: the transcript keeps MICA's version, and says so if a later MICA speaks a higher protocol version. A usage error (exit 2) before any `hello` reads as a MICA too old for JSONL mode.
- **`prompt.conversation`** names the conversation; `time` is only read when it is missing.
- **`$` and `$$`** run on MICA's host and stream `shell-started`, `shell-output`, `shell-done`. The `shell` gate and MACS's refusal of it are gone.
- **Titles:** JSONL mode sends only `idle` and `working`. The transcript's activity comes from the open gate for approvals (🛑) and questions (❓), and the pane re-reports its title as soon as the human answers, so a row stops saying "Needs approval" before MICA's next line.
- **Interrupt** is sent as `{"type":"interrupt"}` (S1). The `eof` reply is gone.
- **Ending a session** is closing stdin: MICA cuts the turn short, saves and exits 0, so `MicaSession.end` no longer sends an interrupt first. SIGTERM after the grace stays as a backstop for a process that isn't listening (a hung ssh).
- **Replies only answer their gate.** MICA holds an early reply for whatever gate comes next, so the transcript only ever sends one when the matching gate is open — the composer, cards and the phone's keystrokes all go through it.
- **Not yet in MICA:** S2 (a resumed conversation's history), C1 (streaming answer text), C2 (tool results). A resumed protocol instance still shows only MACS's own saved tail.

