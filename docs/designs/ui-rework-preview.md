# UI rework preview (122002)

Covers the preview mode of the debug build and the `make-app` preview tool.

- **The design and its reasons** are arch's 110446


## What it is

- **A preview:** the debug bundle `au.fjcp.fx-macroscope.dev` started with `-PreviewScreen NAME`
- **It shows one window** with the named screen, fed by made-up data
- **No harness, no macrospace, no saved state:** nothing of the installed FXMacroscope is touched
- **Closing the window quits it**
- **One at a time:** a new preview replaces the open one


## Where it lives

- `PreviewApp.swift`: `PreviewMode` (reads the argument), `PreviewScreens` (the catalogue of screens) and `PreviewApp` (the window)
- `FXMacroscopeApp.swift`: the `DevBuild` gate starts a preview, after the sampling fixture check
- an unknown screen name exits 64 and lists the known ones
- the first screen is `transcript`, a transcript pane with made-up entries
- a big UI rework adds its first piece as another entry of the catalogue


## Opening one

- **`make-app`** with `preview` SCREEN (and `worktree` for an item's worktree) quits the open preview, builds the debug bundle and opens it
- **`preview-stop`** quits the open preview
- **Quitting** finds the process by the bundle path and sends SIGTERM; it never uses `osascript`
- **It refuses** while a sampling fixture run is going
- **Not with `release`**
- The `make-app` script change installs in a batch; until then, send a screenshot of a demo-mode run instead
