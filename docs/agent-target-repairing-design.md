# Agents tied to a file or folder, and re-paired when it moves

Status: **shipped in macs v1.150.0** (step 4, Look Again, candidates and folder proposals; option B, step 6, not taken up). Designed and **approved by arch, option A** (19 Nov 2026; reviewed at f92ae74), for arch's backlog item 20261117095248, "words" phase 2 (the human agreed all three phases on 19 Nov). Written by macs from arch's `20261119065804-arch-macs`; docs only, nothing built, nothing sent to other repos. Where it names another repo's code, it says what was read and what was only inferred.

- **The idea:** a file agent (the conversation of a file session) and a folder agent (a folder conversation) should survive their target being moved or replaced, with no "orphan" step unless the target really is gone
- **What the brief asked for:** a macOS bookmark and a content hash beside `about.path`, MICA re-pairing at session start (path, then bookmark, then hash), macs re-pairing the orphans it shows, and the same for folders
- **Decisions (arch, 19 Nov):** no bookmarks; file ID with the volume UUID, a hash, and a bounded search; the harness runs the ladder, and macs adds Look Again (`repair`) and the candidates menu; folders use `cwd_id`, and a name match only proposes; `hash` is written whenever `about` is written, at each `editor-saved`, and after each successful pairing at session start, with no polling
- **What the draft recommends:** most of the brief, with one change: **no bookmark in the record.** A file ID and a volume UUID carry everything a bookmark would, readable without CoreFoundation (see "Who can resolve what"); the bookmark stays an option if the human wants it


## Today

### What is recorded

- **A file agent:** `meta.json` of its conversation has `about {kind:"file", path, file_id:{device, inode}, orphaned?}` (fx-microprotocol `docs/file-sessions.md`, "What a conversation is about"; since 1.94.0)
  - `path` is relative to the microspace root, `/`-separated
  - `file_id` is `st_dev` and `st_ino`, "so a rename is recognised"; null when not known
  - `orphaned: true` means the file is gone and nothing matched it; omitted when false
- **Who writes it:** MICA while it holds the conversation (its `mica.lock`), otherwise the harness; either rewrites `meta.json` whole. MICA writes `about` on start (the path from `--file`, the `file_id` it reads) and after its own `file-rename`; the harness writes it for a rename from elsewhere while the agent sleeps, for an orphan, and for a relink
- **The index:** `convos/files.toml` maps a path to a conversation stamp; the `about`s are the truth and the index is made again from them
- **A folder agent:** `about` is absent; the folder is its working directory, `meta.json`'s `cwd` (relative to the root, `.` for the root; fx-microprotocol `docs/working-directory.md`). No ID, no fingerprint
- **A content hash already exists on the wire,** only not in `meta.json`: the editor's `editor-saved` carries `sha256` of what it saved (fx-microprotocol `docs/editor-protocol.md`)

### How a file is followed today

Specified (the harness's code is not read here):

- **The harness follows:** MICA's own `file-moved`, FSEvents renames matched by `file_id`, and "a search by `file_id` within the microspace at startup and when a file goes missing"; no match, `orphaned`
- **The view follows too:** an editor gets `editor-retarget {path}`; a viewer's process is restarted on the new path

### How macs shows it

- **What macs reads:** `Conversation.About` (`Sources/MacsModel/Conversations.swift`) takes only `path` and `orphaned`; macs ignores `file_id` and writes nothing into `meta.json`
- **When it reads:** `AppModel.refreshConversations` lists the conversations whenever the app comes forward and after a relink; there is no watcher on `convos/`
- **A file with a live conversation:** its row is marked by `fileConversation(path:in:)`, which matches `about.path` of a non-orphaned conversation, so a re-paired agent shows on the file's new row with no macs change
- **An orphan:** `AppModel.orphans(in:folder:)` gives it a row under the folder its file was in, or under the root when that folder is gone too; its pane is read-only (`orphanPane`, the history read from the conversation's files) with the note "This file's agent is orphaned: relink it to a file to talk to it"
- **Relinking:** drag the orphan's row onto a file's row, or the row menu's Relink to File… (an open panel at the old folder). Both end in `AppModel.sendRelink`, the harness's `relink {conversation, location, path, replace}`; a file that already has a conversation asks which to keep (`RelinkQuestion`)
- **A folder agent whose folder is gone:** not traced; macs has no "folder orphan" concept. To check with miha and the harness (see "Open questions")
- **isos:** has no orphan or file-agent code (searched; nothing)

### What goes wrong

- **`st_dev` is not stable.** An external or network volume can come back with another device number; the recorded `device` then names nothing, and the harness's ID match fails or, worse, matches another volume's inode
- **The inode changes** when a tool saves by writing a new file and renaming it over the old one, on a copy, a restore from backup, a `git checkout` that rewrites the file, a sync client. The `file_id` search then finds nothing and the agent is orphaned though the file is in the same place or one folder over
- **Nothing identifies content.** A file moved out and back, or copied between microspaces' folders, matches only by path
- **A folder agent has no protection at all:** a renamed folder leaves its `cwd` dangling


## The record

Everything below is additive and optional: a reader that does not know a field ignores it, and `version` stays 2.

### A file agent: `about` gains

| Field        | Type                           | Meaning                                                                                                       |
| ------------ | ------------------------------ | ------------------------------------------------------------------------------------------------------------- |
| `file_id`    | `{device, inode, volume?}`     | as today, plus `volume`: the volume's UUID string, when the platform has one (macOS: `ATTR_VOL_UUID`)         |
| `hash`       | `{algorithm, value, size, at}` | `algorithm` `sha256`, `value` lowercase hex, `size` in bytes, `at` the time of the content (RFC 3339 +offset) |
| `candidates` | `[string]`                     | only with `orphaned`: up to five paths the last search found; see "Re-pairing"                                |

- **`volume`** is what makes `device` safe to distrust: the stored `device` is a hint for the volume mounted when it was written, the `volume` is its name
- **`hash`** is sha256 because `editor-saved` already carries it and the toolbox already computes it; `size` is stored beside it so a search can rule files out by `stat` alone
- **No bookmark field.** Reasons under "Who can resolve what"; if it is wanted anyway, the place is option B there, not this record

### A folder agent: `meta.json` gains `cwd_id`

A top-level key beside `cwd`, written only when `cwd` is not the root (the root is the microspace itself, which is the microspace's concern):

| Field      | Type                       | Meaning                                                                                  |
| ---------- | -------------------------- | ---------------------------------------------------------------------------------------- |
| `dir_id`   | `{device, inode, volume?}` | the folder's identity, as `file_id`                                                      |
| `children` | `[string]`                 | the names of the folder's immediate entries, sorted, at most 64 (the first 64 when more) |

- **Why a top-level key and not `about {kind:"folder"}`:** the spec reserves `about.kind` other than `file` for folder conversations, but macs (and, I would guess, other readers) treats a present `about` as "this is a file conversation" (`Conversation.isFileConversation`). Keeping `about` meaning exactly "file" costs nothing
- **Why names and not a hash:** a folder's content changes all the time, so an exact fingerprint of it would almost never match; a set of names matches by overlap (see "Folders")

### Who writes each, and when

| Field                   | Written by                         | When                                                                                                                               |
| ----------------------- | ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `file_id` and `volume`  | MICA (lock held), else the harness | on start; after a re-pair or a relink; after a `file-moved`                                                                        |
| `hash`                  | the harness                        | whenever `about` is written; at each `editor-saved` (its `sha256`); after each successful pairing at session start; no polling     |
| `hash`, no editor       | MICA or the harness                | a viewer view has no `editor-saved`: hash the file after each successful pairing at session start, and whenever `about` is written |
| `candidates`            | the harness                        | with `orphaned`, when a search finds several                                                                                       |
| `dir_id` and `children` | MICA (lock held), else the harness | on start and on each `cwd-changed`; the names again at sleep                                                                       |

- **One writer at a time** is the existing rule (MICA with the lock, else the harness), unchanged. `hash` follows `editor-saved` (arch's decision), so `meta.json` is rewritten at each save: miha's step is to say if that cost needs a limit
- **macs writes nothing** into `meta.json`: it may be a remote microspace, and macs would be a third writer of a file two already share (the lesson of `read.json` in Reports)


## Who can resolve what

| Identity          | Rust (miha, the harness)                                                                               | Swift (macs)                       |
| ----------------- | ------------------------------------------------------------------------------------------------------ | ---------------------------------- |
| path              | yes                                                                                                    | yes                                |
| `{device, inode}` | yes, `stat`                                                                                            | yes                                |
| ID to path        | yes, `fsgetpath` (libSystem; declared by hand, since the `libc` crate may not wrap it: to check)       | yes                                |
| volume UUID       | yes, `getattrlist` with `ATTR_VOL_UUID`, per mounted volume (`getmntinfo`)                             | yes                                |
| content hash      | yes                                                                                                    | yes                                |
| a macOS bookmark  | only through CoreFoundation or Foundation (`CFURLCreateByResolvingBookmarkData` or `objc2-foundation`) | yes, `URL(resolvingBookmarkData:)` |

- **Measured (19 Nov, from Swift in the sandbox, on this repo's `docs/`):** `fsgetpath(buf, size, &statfs.f_fsid, st_ino)` returned the file's current absolute path in one call, no tree walk and no CoreFoundation, and `f_fsid.val.0` equalled `st_dev`. Not tried from Rust, not tried after a rename or on a second volume; the first is plain FFI, the others should be a test of the step that builds it
- **So the file ID is a fast lookup, not a search:** the harness's "search by `file_id` within the microspace" can be one `fsgetpath` call on macOS (a walk elsewhere, on Linux for a remote microspace), which also removes the walk's cost at startup
- **What a bookmark holds:** for a file on a local volume, the volume UUID, the file ID and a path hint. That is what `file_id` plus `volume` records, in a form Rust can read without a bookmark parser. A bookmark's extra reach (it resolves to a file in another folder of the same volume, and on to one in the Trash) is the same reach `fsgetpath` has, and an `about.path` must be inside the microspace anyway, so a target that left the microspace cannot be recorded
- **What a bookmark costs:** an opaque blob that only macOS can read; a remote microspace's harness may be on Linux; macs would have to write it, with the two-writer problem above; it is tied to the machine and volume, like the inode, so it does not help when the conversation's folder is synced to another Mac
- **Recommendation:** miha and the harness resolve the path, then the file ID (with `volume`), then the hash, in Rust, with no bookmark. macs resolves nothing itself (see "How the user sees it")

**Option B, if the human wants bookmarks anyway:** macs keeps them in its own state, not in `meta.json`: `~/.local/state/fx-macroscope/bookmarks/<microspace>/<stamp>.json` holding the base64 of `bookmarkData` for the file's URL, written by macs when it opens a file session and when it learns of a move (it sees the session's path). When macs shows an orphan with a stored bookmark it resolves it and, if the result is a file in the microspace, sends the existing `relink`. It needs no protocol change and nothing from miha, works only for local microspaces on this Mac, and gives one more rung that the harness cannot use. I would build it only after the ladder below shows a case it misses.


## Re-pairing

### The ladder

Tried in this order, for a file agent; each rung stops at the first answer that is a regular file inside the microspace root and not already another live file conversation's:

1. **Path.** `about.path` exists as a regular file: done. It is the truth even when the content has changed (the flag wins, as the spec says); the `hash` is refreshed, never used to reject
2. **File ID.** `fsgetpath` of `{device, inode}`, on the mounted volume whose UUID is `volume` (the recorded `device` only when no `volume` was recorded). On macOS (APFS) accept it. Where inodes are reused (Linux filesystems), accept it only if the file's size equals `hash.size` or its name equals the old name; otherwise go on
3. **Hash.** A search of the microspace for a file with the same `size` and the same sha256 (below)
4. **None:** `orphaned: true`, as today

### The hash search

- **Where:** the microspace root only; an `about.path` is relative to it, so nothing outside could be recorded. Not `.git/`, not `.microspace/`, not what `.gitignore` ignores, not another microspace nested inside
- **Cheap first:** list the tree, keep the regular files whose `size` equals the recorded one, and hash only those; most files never open
- **Bounded:** skip files above 16 MB, stop after hashing 200 candidates or two seconds, and say so (the agent stays orphaned, with the reason in the pane); a bound that is too tight is a number to change, not a design
- **Not for tiny files:** none when `size` is under 64 bytes, and none for an empty file: every empty file would match
- **When it runs:** at session start for a file agent, at harness startup, and when FSEvents reports the file gone (the existing triggers), never on a timer

### One match, several, none

- **One match:** re-pair. Write `about` (`path`, `file_id`, `volume`, `hash` as read now, `orphaned` cleared) and the index, as a relink does, and follow the move as a rename is followed now (`editor-retarget`, the viewer restarted, `file-moved` to MICA). No question asked
- **Several matches** (copies of the file): if exactly one has the old name, take it; otherwise do not guess. The agent stays orphaned with `candidates` set to up to five paths (the same name first, then the nearest to the old folder)
- **None:** orphaned, `candidates` absent

### How the user sees it

- **A moved agent** is shown under the file's new place, because macs's row marker follows `about.path`. Nothing modal. Worth adding, small: the harness adds a one-line note to the conversation's transcript ("The file moved: docs/notes.md to notes/notes.md"), so the agent and the human both know; whether MICA gets a turn-context line for it is miha's call
- **An orphan** stays as now, under the old folder (or the root), with the composer's note changed from "relink it to a file" to what is known: "The file isn't there. 3 files look like it." with the candidates as a menu on the row and in the pane (each one a relink). Relink to File… (the open panel) stays as the last resort; it is the "Find file…" the brief names, and I would keep the existing label
- **Look Again:** a row menu item and the same on selecting an orphan, which sends the harness a new request `repair {conversation, location}`: "run the ladder now". macs triggers and displays; the ladder lives once, in Rust. This is the one new request, in the harness protocol beside `relink`; the reply is `relinked` or a refusal with a reason
- **Why macs does not run the ladder itself** (the brief had it re-pair the orphans it shows): it would be the ladder twice, in two languages, and `sendRelink` needs the window's harness anyway, so a Swift ladder works in exactly the cases the harness could have done it. The case it adds, a file that comes back while the harness was not looking, is covered by Look Again and by the harness's startup search


## Folders

A folder agent has no content to hash, so its identity is its place and its neighbours.

- **The ladder:**
  1. **Path.** `cwd` exists as a directory: done
  2. **Directory ID.** `fsgetpath` of `dir_id`; a directory inside the microspace root, not the root
  3. **Names.** Search the microspace's directories (names only, one `readdir` each, the same exclusions as the file search) for the one whose entry names overlap `children` most. Candidate: overlap at least 80% of the larger set and at least three names in common, and the best by a margin of at least 20 points over the second; a folder with the same name as before gets 10 points
  4. **None:** the folder agent is **not** orphaned (it has no file to lose); it keeps its `cwd`, which now names nothing, and what that does is the open question below
- **Auto or asked:** rungs 1 and 2 re-pair without asking. Rung 3 is a heuristic, so it **proposes** and the user confirms (a row note "The folder moved to docs/new-name/? Use it" with Use and Not now); a wrong guess here would put an agent's shell commands in the wrong folder
- **What re-pairing does:** `cwd` and `cwd_id` are rewritten; a live session is told through `cwd-changed`'s mechanism (not specified for an outside change: to settle with miha)
- **Not asked of folders:** a hash of children, or any content; a folder's name set is enough to propose, and the user decides


## Steps

| Step | Repo                 | Work                                                                                                                                                                   | Depends on |
| ---- | -------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- |
| 1    | mitp                 | the serde types: `FileId.volume`, `About.hash`, `About.candidates`, `cwd_id` (`dir_id`, `children`), the `repair` request and its refusal reason; fixtures; the spec   |            |
| 2    | miha and the harness | write `volume`, `hash`, `cwd_id` (the harness for `hash` from `editor-saved`); `fsgetpath` by FFI; the ladder at start, at harness startup and on a file going missing | 1          |
| 3    | the harness          | the `repair` request; the hash search with its bounds; `candidates`; the transcript note                                                                               | 1, 2       |
| 4    | macs                 | read `candidates` and `cwd_id` (display only); the orphan's note and candidates menu; Look Again; the folder proposal row; docs; no change to what it writes (nothing) | 1, 3       |
| 5    | isos                 | none needed for re-pairing: a re-paired agent shows where its file now is. Only if isos is to show orphans (it shows none today), the same pane note as macs           | 3          |
| 6    | macs, optional       | option B: local bookmarks, an extra rung before Look Again; only on the human's word                                                                                   | 4          |

- **The harness is listed** because the spec gives it the following of files and the writing of `about` for a sleeping agent; the brief's table named miha, not the harness, so this is the row to check
- **Compatible by construction:** every field is optional and every reader that ignores them keeps today's behaviour; the ladder's rungs 1 and 2 are what the spec already says, so step 2 can ship before steps 3 and 4 and bring the volume and hash with it


## Step 4 as written in macs

Written 19 Nov on a branch for arch's review, and released in v1.150.0; it pinned fx-scopekit 6.9.0, which adds `HarnessRequest.repair` and `HarnessClient.repair(conversation:location:)` (additive over 6.8.0).

- **Read from disk:** `Conversation.About.candidates` (`about.candidates`: only paths inside the microspace, in order, never the root) and `Conversation.cwdProposal` (`cwd_proposal.path`, normalised; none for the root or a path that climbs out). `Session.cwdProposal` carries it to the row at each reconcile. Nothing is written to `meta.json`
- **Look Again:** the orphan pane's button and its row menu; for a folder conversation, the inactive view's button, shown only when its folder is gone from this Mac's disk. `WindowHarness.repair` sends `repair` with the conversation's stamp and the microspace's location. `relinked` pairs it, and the conversations are read again; a refusal is shown as a note, and read again when it may have changed the record (`proposed`, `several-matches`, `search-limit`, `no-match`, `not-an-orphan`)
- **Reason codes are strings:** `RepairWords.refusal(reason:message:folder:)` switches on the text, since `not-found` and `held-elsewhere` are `relink`'s too and `RelinkReason` would stand for half of them. An unknown or missing code shows the harness's message
- **A live session:** `held-elsewhere` reads "A session is using this agent now, and a running session is never re-paired. Look again when it has ended."; Look Again is offered again at once, as it is never disabled by the refusal
- **Candidates:** the pane says how many files look like the orphan (`RepairWords.orphan`) and offers them in a Looks Like… menu there and on the row; choosing one is the orphan's `relink` (`relink(_:toCandidate:)`), asking first when that file has an agent of its own. Relink to File… stays as the last resort
- **The folder proposal:** the inactive view says "The folder may have moved to $/…/" with Use This Folder (`relink` with the directory as its path) and Not Now. Not Now is kept for the run of the app only (`dismissedProposals`, keyed by conversation and folder, so another proposal shows again), because this app writes nothing to the record
- **Not done here:** a running folder session's own row (a live session is never re-paired); a remote microspace (`relink` needs the local microspace's root, as it does today)


## Open questions

- **A folder agent whose folder is gone, today:** what MICA and the harness do with a `cwd` that names no directory is not in the spec I read; macs shows such a conversation under its `cwd`'s row or the root (not traced). **Miha's to answer, in its step**
- **`fsgetpath` from Rust and across volumes:** the Swift probe worked on the system volume only; the Rust FFI, an external volume and a rename should each be a test in step 2; **miha's to answer, in its step**
- **How often `hash` is written:** settled by arch: whenever `about` is written, at each `editor-saved`, and after each successful pairing at session start; no polling
- **Copies:** `file-duplicate` makes a file with the same content as an agent's file; while the original stands, rung 1 wins, but if the original is later deleted rung 3 finds the copy and re-pairs to it. Probably right (the content lives on); it is stated so it is chosen
- **A nested microspace:** its files are not searched, so an agent whose file moved into one is orphaned; probably right
- **Bookmark or not:** settled by arch: not (option A). Option B stays in the draft as the way back if a case turns up
