# What a clicked link may do

Since 205003 (6 Dec; fx-agents-arch's `2026-12-02-security-fixes-macs-url-and-links.md`, macs-2), every link click goes through one policy, `LinkPolicy` in `MacsModel`. This covers the transcript's written links, a terminal's ⌘-click, a link's right-click menu and a mail file's Open. Each place's own design says how its links look and where they come from.

- **Why:** an agent writes the links, so a click must never run anything.
- **Web and mail addresses** (`http`, `https`, `mailto`) open with their default app.
- **A file of the window's microspaces** opens in a viewer, where one can open (the transcript's links; a terminal has no viewer, so it reveals it).
- **A document** opens with its default app, as a Finder double-click would.
  - A document is a file with no execute bit, whose type is text, an image, a PDF, audio or a movie.
  - Never one that runs: an executable, a script (a `.command`, `.py` or `.scpt`), a bundle (an `.app`), or a configuration profile (`.mobileconfig`, whose opening starts its install).
  - A symlink is judged by the file it leads to.
- **Any other file or folder** is shown in Finder, selected: a `.command`, an app, a `.jar`, a folder.
- **Any other scheme** beeps: `fx-macroscope:`, `ssh:`, `x-apple.systempreferences:`, and the like.
- **A missing file** beeps.
- **The link menu** follows the same lines:
  - Open Link only for a web or mail address.
  - Open With ▸ only for a document outside the window.
  - Show in Finder for any file outside it.
- **File types** come from Launch Services, which the sandbox can't reach: there every file has a dynamic type, so nothing counts as a document. The tests (`LinkPolicyTests`) run on the host, through `swift-test`.
