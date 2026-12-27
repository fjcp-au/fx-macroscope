# Plan: protocol instances on the iPhone

Status: built 18 Oct, straight after planning (the human: "plan it out … then go on and do it"), shipped in v1.16.0. Hand checks: `product-backlog.md` ("Hand checks" — protocol instances on the iPhone).

Since v1.15.0 the Mac shows a protocol instance (MICA over its JSONL protocol — the flag-free protocol core since MICA 1.46.0) as a native transcript, but the iPhone app still shows every instance as a terminal screen: for a protocol instance, the transcript flattened to text, with terminal keys that mean little. This brings the phone in line with the Mac: a protocol instance opens as a transcript, with the same cards for approvals and questions, and the same composer. Terminal instances keep the terminal screen.

Nothing changes in MICA (the human, 18 Oct: no fx-microagent changes; anything MICA would need goes in a to-do doc there). Nothing here needs MICA: the Mac already holds the whole transcript.


## The API (MacsRemoteAPI, additive)

Older Macs and older phones keep working: every field is optional, and the phone only uses the new routes for an instance the Mac marks as a protocol instance.

- **`RemoteInstance.renderer`**: `"protocol"` for a protocol instance; nil for a terminal (and from any Mac before v1.16).
- **`GET /transcript?i=<id>&limit=<n>`** → `RemoteTranscript`:
  - `entries`: the last `limit` entries (default 300, at most 2,000), each a `RemoteEntry`: a stable integer `id`, a `kind` string (`earlier`, `submission`, `decision`, `answer`, `notice`, `tool`, `progress`, `shell`, `stray`, `diagnostic`, `status`) and the fields that kind uses (`text`, `voice`, `name`, `args`, `attention`, `log`, `command`, `shared`, `output`, `code`, `done`). An unknown kind shows as its text, so a newer Mac's additions never break an older phone.
  - `gate`: what MICA is waiting for — `{kind: "prompt"}`, `{kind: "approve", command, detail}` or `{kind: "reply", request}` — or absent while it works.
  - `isRunning`, `activity`, `contextPercent`, `provider`, `conversation`, `micaVersion`.
  - 404 for an unknown instance or a terminal instance.
- **`POST /respond`** `{instance, action, text?, answer?, comment?}`, where `action` is `submit` (text at the prompt or as a question's answer), `decide` (`answer` `y`, `5` or `n`, plus a comment) or `interrupt`. It goes through the same transcript methods as the Mac's own buttons, so a reply is only ever sent for the gate that is open.
  - 404 for an unknown or terminal instance, 429 under the existing write limit, and **409** when MICA isn't waiting for that answer (the gate moved on): the phone says so and refreshes.

`/screen`, `/send` and `/approve` stay as they are, so the web dashboard and swipe-to-approve keep working for both kinds.


## The Mac

- `RemoteSpaceProviding` gains `remoteTranscript(for:limit:)` and `remoteRespond(to:_:)`; `AppModel+Remote` maps a `ProtocolPane`'s `MicaTranscript` to the wire types and calls its `submit`/`decide`/`interrupt`.
- `RemoteHub` finds the owning window and applies the write limit, as for `/send`; `RemoteServer` adds the two routes.


## The iPhone

- **Opening an instance** picks the screen by `renderer`: a protocol instance opens `TranscriptScreen`, a terminal one the existing `InstanceView`.
- **`TranscriptScreen`**, in iOS idiom, matching the Mac's transcript:
  - the entries, newest at the bottom, kept scrolled to the end: your messages tinted with `›`, answers in monospace, notices (harness green), tool calls (name and first argument line; red for approval-needing calls; tap to expand the arguments and log lines), progress lines, `$`/`$$` output, stderr and status lines;
  - **approval card**: the command, Show Details, an optional comment, Deny and Approve, and Approve for 5 Minutes;
  - **question card**: MICA's question, a multi-line answer, Send and Withdraw;
  - **composer** at MICA's prompt, with the context fill and provider beneath; while MICA works, a Stop button;
  - the header and options menu as on the terminal screen (title, state, text size, Copy Transcript);
  - polls `/transcript` every 1.5 s while open, as the terminal screen polls `/screen`.
- **Demo mode** gets a protocol instance ("Release notes", in fx-work's fx-microagent microspace) with an approval open, and `DemoTransport` serves `/transcript` and `/respond` from a small pretend transcript, so the UI tests and screenshots cover it.


## Tests

- **MacsRemoteAPI:** the new types round-trip; an older payload (no `renderer`) still decodes; unknown entry kinds decode; the client's paths, bodies and the 409 mapping.
- **Mac:** `/transcript` and `/respond` through the hub and server (404 for terminal instances, 409, 429); the `AppModel` mapping from a real `ProtocolPane`.
- **iPhone unit:** the pretend Mac's transcript and responses.
- **iPhone UI:** open the protocol instance, approve from the card, send a message, answer a question.


## Release

v1.16.0: the Mac serves the new routes and the iPhone app uses them; both must be updated together for the phone to show transcripts (an older pairing on either side falls back to today's behaviour).


## As built (18 Oct)

Built as planned, with these details settled on the way:

- **`InstanceScreen`** picks the screen once, from the first time the instance is known, so a protocol instance that closes doesn't flip to the terminal screen under the user.
- **The question card's button is "Send Answer"** (the composer's is "Send"), and Withdraw interrupts, as on the Mac.
- **Swipe-to-approve** keeps using `/approve`: the Mac reads the keys as the approval's answer for a protocol instance, and the pretend Mac does the same.
- **`MacConnection.describe`** words the new `notWaiting` error ("MICA isn't waiting for that any more.").
- **Demo mode** has "Release notes" in fx-work's fx-microagent microspace: an approval, then a question, then the prompt, so one UI test walks every card. `FX_DEMO_SCREEN=transcript` opens it, and CI screenshots it as `transcript-light.png` and `transcript-dark.png`.
- **The web dashboard** is unchanged: it still shows a protocol instance as `/screen`'s plain-text transcript.
