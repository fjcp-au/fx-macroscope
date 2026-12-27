# plan.md — the four-item batch (24 Oct)

Implements four backlog items: open-finder, queue-messages, image-paste-scp
(the bridge half), select-copy. Easiest-first. Tracker only — the backlog is
the source of truth for what the items ARE.

## Ground rules

- One commit per item; docs in sync (functional design, backlog) before each commit
- Tests green before each commit; compiler warnings read, not grepped away
- Branch off main; ff-merged when the batch ships (same flow as the 23 Oct batch)


## Order

| #   | item            | status | notes                                               |
| --- | --------------- | ------ | --------------------------------------------------- |
| 1   | open-finder     | done   | commit 0264f0c                                      |
| 2   | queue-messages  | done   | commit 1068e5f                                      |
| 3   | image-paste-scp | done   | staging → scp → cleanup; remoteTarget on the launch |
| 4   | select-copy     | done   | Copy Whole Transcript item + View as text mode      |
