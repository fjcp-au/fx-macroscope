# plan.md — the "Next up" batch

Implements every item in `docs/product-backlog.md` under "Next up" (as of commit 21845ef), one at a
time, on branch `next-up-batch`. Order is easiest-first with dependencies respected. This file is
the tracker: after a context compaction, read it, compare it with `git log`, and carry on from the
first `todo`.


## Ground rules

- One commit per item on `next-up-batch`; nothing is pushed — the human reviews the branch.
- Before each commit: sandboxed `swift test` green (host-only tests via the `swift-test` script
  where the item touches gated areas), compiler warnings read, docs in sync
  (`docs/functional-design.md`, `docs/technical-design.md`), and the shipped item removed from
  "Next up" in the backlog.
- Items with "Settle:" questions get a conservative call, recorded below; any can be vetoed and
  redone.
- Unsandboxed tools only while the human is present (he is) and only where genuinely needed: branch
  creation was one; a root-level `plan.md` write was denied by the sandbox, so this file lives in
  `docs/plan.md` following the `plan-2026-10-21-styling.md` precedent.


## Order

| #   | item                         | why here                                           | status                                             | commit  |
| --- | ---------------------------- | -------------------------------------------------- | -------------------------------------------------- | ------- |
| 1   | client-host                  | quick: verify the MACS half on every remote launch | done                                               |         |
| 2   | modifier-enter + enter-sends | keyboard cluster; the two resolve each other       | done                                               | with 3  |
| 3   | enter-approves               | completes the keyboard cluster                     | done                                               | e3a6d5d |
| 4   | command-history              | self-contained composer work                       | done                                               | see git |
| 5   | agent-cwd                    | small once the investigation is done               | done                                               | see git |
| 6   | shell-joins                  | contained store/window logic                       | done                                               | see git |
| 7   | move-microspace              | same code area as 6                                | done                                               | see git |
| 8   | activity-enum                | prerequisite: honest activity for 9                | done                                               | see git |
| 9   | row-icons                    | depends on 8                                       | done                                               | see git |
| 10  | select-copy                  | medium; rides saved entries, not the rendered view | done                                               | see git |
| 11  | image-paste                  | diagnosis first, then the two halves               | done (half-1; half-2 → backlog [^image-paste-scp]) |         |
| 12  | click-file-line              | SwiftTerm spike, then implement                    | done                                               | see git |
| 13  | remove-terminal-mica         | big restructure; shrinks the surface for 14        | done                                               | 140412f |
| 14  | split-window                 | biggest UI lift, last feature                      | done                                               | de377be |
| 15  | allow-list                   | blocked on MICA — see below                        | blocked                                            | f73261e |


## Decisions I am making (veto any)

- **1 client-host** — verify every remote launch (terminal AND protocol) exports
  `FX_MACS_CLIENT_HOST`; fix any gap found; else this is verification plus a docs note. The MICA
  half is out of this repo.
- **2+3 keyboard cluster** — Shift-Enter inserts a line break, Enter sends, in both the Mac
  composer and the question card's answer field; Option-Enter also breaks (special characters
  suppressed if SwiftUI allows). Approval card: Return approves only when the comment field is not
  focused or is empty — a half-typed comment never approves. Esc denies (unchanged); Esc while
  MICA runs stays Interrupt.
- **4 command-history** — per-session history; ↑ from an empty/untouched field walks back, ↓ walks
  forward, navigating away restores the draft; the phone does not share it (wire untouched).
- **5 agent-cwd** — MACS-side deliverable: a new agent session may pick a subdirectory of the
  microspace (context menu with picker), saved/restored in the macrospace document like a shell's
  cwd. MICA announcing its own cwd stays MICA-side.
- **6 shell-joins** — exact-path match joins an already-open microspace in any window and raises
  it; subdirectories do NOT auto-join (too surprising).
- **7 move-microspace** — context menu on a microspace header: Move to Window ▸ …; both documents
  marked dirty; the source window may end up empty (an "Untitled" document).
- **8 activity-enum** — `TerminalEvent.activityChanged(MicaActivity?)` end to end; titles become
  display-only; tests pin the transitions (idle especially — that is the "the words lie" bug).
- **9 row-icons** — distinct glyph + tint left of the name per state; the words become VoiceOver
  labels; `SessionRowPresentation` stays the shared table and gains the mapping; phone untouched.
- **10 select-copy** — per-row context menu: Copy (the whole saved entry, banked text included)
  and Copy from Here (that row to the end). No cross-row drag selection (the heavy option that
  gives up per-row views). Phone transcript checked; changed only if trivial.
- **11 image-paste** — DONE (half-1). Diagnosis: the SwiftUI field editor validates
  strings-only, so an image-only pasteboard left Edit ▸ Paste disabled (nil-target
  `NSText.paste:`) and ⌘V beeped — `onPasteCommand` never fired. Fix: `PasteCoordinator`
  is the menu item's target; image payloads route to the KEY WINDOW's composer (one sink
  per window, `PasteWindowWiring`), everything else falls through to the native paste.
  Remote paste refuses visibly (never a silent eat): `LaunchCommand.remote` now passes
  `currentDirectory: nil` (was a dummy HOME → silent mis-save to the work Mac). The scp
  bridge (half-2) is its own backlog item [^image-paste-scp].
- **12 click-file-line** — DONE. Spike found the hook: SwiftTerm 1.99.0 ships Ghostty-style
  implicit link detection (relative paths, `file.swift:12`, `file.swift:12:4`), cmd-click
  gated (default `hoverWithModifier`), delivered at the delegate's `requestOpenLink` — whose
  DEFAULT opens the file and throws the line away. So: `NovaLink` (pure, 13 tests) routes a
  local file (+line/col) to `nova://open?path=…&line=12:5`; other URLs (https:, mailto:)
  ride the system handler; remote sessions (nil cwd), missing files and bare words are a
  quiet no-op. Interception lives in `ClipboardReadGuard.onLink` (the guard already sat
  between the view and its delegate); `TerminalPane` tracks the cwd (launch + OSC 7) for
  relative resolution. Gotcha logged: `name.swift:3` PARSES as a scheme URL — require
  `://` or a known schemeless scheme before calling a link native.
- **13 remove-terminal-mica** — DONE v1.23.0. MICA sessions are always protocol transcripts;
  shell tabs remain (that is where the `mica` TUI runs). `LaunchCommand.session`'s renderer
  parameter is legacy signature — the KIND decides: MICA takes `-T`+`BatchMode=yes` remote
  (pipes carry the protocol), a shell keeps `-tt`. `addSession`/restore coerce the renderer
  (kind decides; old files' terminal MICA upgrades to a transcript); saves carry `"protocol"`
  for MICA and no renderer string for shells. Titles state NOTHING now (`titleChanged` is a
  sign of life + row name; `updateTerminalTitle` never re-parses an activity) — the activity
  is the pane's stated enum only, and `AttentionNote` is deleted: an ask reaches the app as
  the gate note (`notificationReceived` → `micaAsked`), bannered once per open ask (the
  duplicate condition: bannered + same body + the activity still an open ask). `PaneFactory`
  still dispatches on renderer (shells need `TerminalPane`), `startSession`'s renderer default
  flipped to `.transcript` for the MICA callers. Attention tests converted to gate-note
  flows; WindowManager badge test drives fake panes (`makeModel(factory:)`).
- **14 split-window** — DONE v1.23.1. `AppModel.pinnedSessionID` (nil = no split) +
  `togglePin` (a toggle; pinning the SELECTED session pins nothing — the main pane would
  show it twice) + `pinnedPane` (nil when the pinned session closed or exited — the pane
  clears rather than ghosting; a restart swaps the pane and survives the pin). The pinned
  session counts as on screen (`isOnScreen`) when the window is key, so its asks don't
  banner. View: `DetailView` swaps to an HStack with `PinnedPaneView` (own header: row
  title + unpin button; embed keyed by `ObjectIdentifier(pane)` so a restart re-embeds).
  Row context menu: Pin to Split / Unpin from Split. NOT persisted in macrospaces
  (deliberate — a window layout, not a composition); unpins on move (`liftPanes`).
- **15 allow-list** — done-as-far-as-MACS-can-go (v1.23.1): blocked on MICA carrying the
  request over its protocol. The backlog note [^allow-list] now says exactly what MICA
  must ship and what MACS does when it does; no MACS-side code.


## If resuming after compaction

- Read this file, then `git log --oneline -20` on `next-up-batch`; the first `todo` in the table
  is the next item. Statuses are updated in the same commit as each item.
- If an item turns out bigger than the backlog suggests, it is split into commits and noted here —
  never silently.
