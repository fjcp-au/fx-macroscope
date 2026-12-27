# Plan: conversation record, macrospace format, tab switching and sidebar tick

Decided 30 Oct 2026. This covers four linked topics, plus format versions on every file written to disk, and a work plan by repo with checkpoints.

Backlog items this replaces or decides (in fx-agents-arch's `docs/product-backlog/` since 5 Nov):

- `20261030035814-switching-tabs-pegs-the-main.md` (topic 1)
- `20261030035815-idle-sidebar-timelineview-re-lays.md` (topic 2)
- `20261029025127-question-saving-scrollback-in-macrospace.md` (topics 0 and 3)

Related but not in scope: `20261030084548-show-a-conversation-s-history.md` (show history on demand after a switch) and `20261030085243-a-macrospace-is-a-folder.md`.


## Terms

- **Session:** one live run of a MICA process, or of a shell, inside a MACS tab.
- **Conversation:** MICA's long-running dialogue, saved under its conversation directory. A session opens one conversation at a time and can switch.
- **Segment:** one file of a conversation, covering the span from one compaction to the next.


## Format versions on every file on disk

**Functional**

- Every file a MACS or MICA component writes says what it is and which version of the format it uses.
- An unknown or missing version is refused with a clear message, never guessed at.

**Technical**

- JSON files: top-level `"format"` (a fixed name such as `"fx-macroscope-macrospace"`) and `"version"` (a whole number).
- JSONL files: the first line is a header, e.g. `{"format":"mica-conversation-segment","version":1}`.
- The version is bumped only by a breaking change. Adding an optional key is not a breaking change.
- Hand-written TOML config is excluded.
- Write JSON with `.withoutEscapingSlashes` (Swift) or the equivalent everywhere, so paths read as `/a/b`, not `\/a\/b`.


## Topic 0: macrospace file format v3

**Functional**

- A macrospace file holds layout only: which microspaces, which sessions in each, and which one is selected. It holds no history.
- Old files (v2 and earlier) are refused with a clear message. No migration.
- A session's directory is stored relative to its microspace. This leaves the door open for limiting a macrospace to one folder and its descendants later.

**Technical**

- Shape (missing keys mean the default; never write `null`):

```json
{
  "format": "fx-macroscope-macrospace",
  "version": 3,
  "microspaces": [
    {
      "path": "/Users/me/Development/fx-agents/fx-macroscope",
      "sessions": [
        { "kind": "agent", "conversation": "20261030-151200-plan", "title": "Plan" },
        { "kind": "shell", "directory": "Sources" }
      ]
    },
    {
      "host": "studio",
      "path": "/Users/me/work/site",
      "sessions": [ { "kind": "agent" } ]
    }
  ],
  "selected": { "microspace": 0, "session": 0 }
}
```

- `host` is present only for remote microspaces.
- Dropped: `windows` (one macrospace is one window), `isKey`, `renderers`, `scrollbacks`, `transcripts`, and the parallel arrays lined up by index.
- Encoder: `.prettyPrinted` and `.withoutEscapingSlashes`. Drop `.sortedKeys` so `format` and `version` come first, after checking that the encoder keeps the declared key order (if it doesn't, keep `.sortedKeys` and accept the order).
- Small choices for the implementing agent, defaulting to the first option:
  - `"agent"` rather than `"micro-agent"` as the session kind.
  - Not saving the session pinned to the split view, or the window frame, for now (both are optional keys that could be added later without a version bump).


## Topic 1: switching tabs pegs the main thread

**Functional**

- Switching tabs is instant and costs almost nothing, however long the transcript is.

**Technical**

- Root cause: a regression in v1.21.2 (`6d94078`). `ProtocolPane.view` became a computed property that builds a new `NSHostingView` on every access, so every `TerminalHostView.updateNSView` re-embeds and rebuilds the whole transcript (an eager `VStack` of up to 300 entries).
- Fix, going straight to the target design: an AppKit container `NSView` holds every session's panel as a child, and sets `isHidden` on all of them except the selected one. SwiftUI stays inside each transcript panel; no SwiftUI `ZStack` of panels.
- Handle:
  - Call `requestRedraw()` on a SwiftTerm shell pane when it's shown.
  - Move first-responder focus to the shown panel on every switch.
  - While a session is pinned to the split view, its panel lives in the second pane; it goes back to the container when it's unpinned.
  - Build each panel when its session opens, or on first show.
  - Hidden panels still lay out on window resize. That's acceptable; defer their updates only if it shows up in a profile.
- Removes the re-scroll-on-embed hack and the reparenting code.
- Acceptance: `sample <pid> 30` while switching tabs repeatedly; the main thread should sit far below the 96% measured.


## Topic 2: the idle sidebar tick

**Functional**

- The sidebar's time label shows "now" for under a minute, then minutes, hours and days. No seconds.
- The label never changes the row's width.

**Technical**

- Change the `TimelineView(.periodic(from: .now, by: 1))` in `NavbarView` to a 10-second period: a 90% cut in wakeups, with no scheduled timers that could be missed.
- Give the time label a fixed width (monospaced digits, sized for the widest value).
- The activity ring (`isActive`, 3-second window) would lag by up to 10 seconds on this tick. Either accept the lag, or clear the ring with a one-shot timer set when activity arrives. The implementing agent picks, preferring the simpler option if the lag isn't noticeable.


## Topic 3: the conversation record and scrollback

**Functional**

- MICA's conversation is the complete record of what happened: user messages, assistant text, tool calls with their arguments, tool results, shell output with exit codes, approvals, notices, and compactions with their summaries.
- It stores meaning, not how any client draws it.
- A conversation is a series of segments. A compaction closes the current segment and starts a new one, which opens with the summary. Nothing is lost at a compaction; the old segment stays on disk.
- The model's context is built from the current segment only. MICA never reaches back past a compaction.
- Opening a session on an existing conversation (new session, opening a macrospace, restarting) replays the current segment to the client, so the scrollback reappears.
- Switching conversations mid-session does not replay; the client draws a divider naming the new conversation. (Showing history on demand is a separate backlog item, for later.)
- MICA owns these rules. Clients (MACS, FXIsoscope via MACS, MICA's terminal REPL) draw what arrives.
- Shell sessions show only their current run's output. No saved tail.
- There's no purge feature: delete the conversation instead.
- Existing conversations are not migrated. MICA refuses them with a clear message, naming the directory so the human can delete it.
- Two artefacts remain: the conversation record, and the YAML session log (for debugging only). The macrospace file no longer holds any history.

**Technical**

- The conversation directory holds segment files, JSONL and append-only, named with a sortable timestamp (e.g. `2026-10-30T151200.jsonl`), each starting with a header line. `attachments/` is shared across segments.
- A new segment opens with the compaction summary, followed by copies of any messages kept word for word, so each segment stands alone.
- Loading drops an incomplete final line (a crash mid-write).
- Each entry has a `kind` (e.g. `user`, `assistant`, `tool_call`, `tool_result`, `shell`, `approval`, `notice`, `compaction`), a timestamp, and kind-specific fields. The exact schema is written in the spec step (checkpoint 1).
- The protocol's `history` event (today `{role,text}` for the last 20 messages, ignored by MACS) becomes a full-fidelity replay of the current segment, sent only at session start.
- The Claude core compacts its own session, so it must report when that happens, and MICA must start a new segment with Claude's summary.
- **Decide in the spec step:** who writes the segment file. Recommended: the agent (fx-microharness) is the only writer, because it alone sees approvals and notices, and the cores report their entries to it over `core_wire`. At session start the agent hands the current segment to the core to rebuild its context. The alternative, where the cores keep writing and the agent writes into the same file, means two writers per file and is best avoided.


## Who does what, by repo

**fx-microharness** (MICA: agent, protocol, REPL)

- Write the spec: segment schema, header lines, the `history` replay events, the divider-on-switch event, the compaction rule, and the `core_wire` messages the cores need. Put it in `docs/protocol.md` (and a segment-format doc).
- Implement the segment writer and reader (in `mica-protocol` if the cores need it too), refusing old conversations, replay at session start only, and the divider on switch.
- Add format versions to every file it writes (e.g. the conversation directory's metadata and the session log header).
- Teach the terminal REPL to draw a replay.

**fx-microloop** (micro core)

- Stop writing `conversation.json`; report entries to the agent over `core_wire` (or write segments, depending on the spec decision).
- Compaction ends the segment: send the summary and the messages kept word for word.
- Build the model's context from the segment the agent hands over at session start.

**fx-microclaude** (Claude core)

- Same as fx-microloop for reporting entries and rebuilding context.
- Detect Claude's own compaction (from its stream) and report it, with the summary, so a new segment starts.

**fx-macroscope** (MACS)

- Topic 1: the hide/show container.
- Topic 2: the 10-second tick and fixed-width label.
- Topic 0: macrospace format v3, refusing old files.
- Format versions and `.withoutEscapingSlashes` on every JSON file MACS writes. The macrospace is the only one: hosts have been `hosts.toml` since v1.13 (excluded, like hand-written TOML), and MACS writes no other JSON to disk.
- fx-scopekit's `MicroProtocol`: decode the replay and divider events; draw them in the transcript.
- Stop saving transcripts and scrollbacks; shells start empty.
- fx-scopekit's `MacsRemoteAPI`: only additive changes (e.g. a divider entry kind), so FXIsoscope keeps building.

**fx-isoscope** (iPhone app)

- Draw any new entry kind added to MacsRemoteAPI (e.g. the divider), or ignore it gracefully.
- Run its `xcode-test` build against MACS before MACS tags any MacsRemoteAPI change.
- Add format versions to any file it writes (e.g. pairing data).


## Order of work and checkpoints

Simple over optimal: three phases, each ending in a checkpoint that everyone waits for.

**Phase 1 (all in parallel)**

- fx-macroscope: topic 1 (tab switching). Ship it on its own.
- fx-macroscope: topic 2 (sidebar tick). Ship it on its own.
- fx-microharness: write the spec, and settle who writes the segment file.

**Checkpoint 1: the spec is agreed**

- The human reviews and approves the spec in fx-microharness's docs.
- Every later step builds against that spec.

**Phase 2 (all in parallel)**

- fx-microharness: segments, refusing old conversations, replay at session start, the divider, format versions, the REPL drawing a replay.
- fx-microloop: report entries, compaction starts a segment, rebuild context from a segment.
- fx-microclaude: the same, plus detecting Claude's compaction.
- fx-macroscope: `.withoutEscapingSlashes` on the JSON it writes (the macrospace and the remote API's responses; the macrospace's `format` and `version` come with v3 in phase 3); `MicaProtocol` decoding the new events against fixture files from the spec. Don't ship the macrospace v3 or the dropped scrollback yet: until MICA replays, that would lose history on reopen. Done 31 Oct: v2's events decode and protocol 2 is accepted without a warning, but nothing draws them yet.
- fx-isoscope: format versions on its own files. Done 31 Oct with no change: it writes no files. Pairing tokens are in the Keychain; the paired-Mac list and the last selection are JSON values in UserDefaults that only the app reads, so they stay unversioned (versioning them would force re-pairing for no gain). Version them if a breaking change ever comes.

**Checkpoint 2: MICA release with segments and replay**

- Both cores and the agent released together, tested from the terminal REPL: start, talk, compact (both cores), quit, restart and see the replay; switch conversations and see the divider; an old conversation is refused cleanly.

**Phase 3 (fx-macroscope first, then fx-isoscope)**

- fx-macroscope: draw replay and divider; macrospace format v3; stop saving transcripts and scrollbacks; shells start empty; any additive MacsRemoteAPI change. Done 2 Nov, ships v1.26.0: no MacsRemoteAPI change was needed (the divider reaches the phone as a `status` entry).
  - Turns that ended `failed` or `interrupted` can still replay `assistant`, `tool_call` and `tool_result` entries (microclaude sends them as they complete): draw them like any other turn.
  - A core's own compaction arrives as a `compaction` entry with `kept: 0`, sometimes with `pre_tokens`/`post_tokens`; earlier entries stay in the record without a `kept` flag, so drawing every entry shows the whole conversation.
  - Conversation IDs on the wire are short from protocol 2 (the slug when named, else the stamp's time, e.g. `093512`): show them as they arrive. MACS saves the announced ID in the macrospace and relaunches with `fx-microharness <id>`, but a short ID can match several conversations (a time matches every conversation started at that second, on any day) and goes stale on a rename; MICA refuses either with exit 2. Agreed with fx-microharness 31 Oct: `conversation-changed` gains an optional `stamp` (e.g. `2026-10-31-093512+1100`), unique and rename-proof, which MICA resolves as a prefix. MACS shows `id` and saves `stamp`, falling back to `id` when it's absent. Done 31 Oct, ahead of phase 3 (fx-microagent 8bec8d3).
  - microclaude's tool results never carry attachments, and its tool names arrive without the `mcp__mica__` prefix, as MACS already labels tool rows.
- fx-isoscope: draw the new entry kinds; run `xcode-test` before MACS tags.

**Checkpoint 3: hand check across MACS and FXIsoscope**

- Open an old macrospace (refused with a clear message), build a new one, quit and reopen: the layout comes back and agent tabs replay their current segment.
- Switch tabs with long transcripts while sampling the main thread.
- Watch the sidebar idle for a few minutes.
- Check the same conversation on the phone.
