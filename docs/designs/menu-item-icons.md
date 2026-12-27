# Menu item icons

The SF Symbol beside each of FXMacroscope's menu items (062014; fx-agents-arch's `docs/analyses/062014-menu-item-icons.md`).


## The idea

- **Sprinkled:** an icon where Apple's own apps put one, or where the app already has a symbol for the thing; none where nothing fits
- **One action, one icon:** a row's, a link's and the menu bar's item for the same action share a symbol (`RowCommand.symbol`)
- **The app's own symbols:** an item that opens or makes one of the app's things uses that thing's symbol (agent `sparkles`, shell `terminal`, favourites `star`; the column strip `rectangle.split.3x1`)
- **Settings keeps `gearshape`:** the sidebar's shell row still draws `gearshape` too; arch has been told
- **The system's icons stay the system's:** since macOS 26, AppKit gives an icon to items wired to a standard action (Undo, Cut, Copy, Paste, Select All, About, Hide, Quit, Minimize, Zoom, Bring All to Front, Enter Full Screen, Close, Help)
  - those items are left alone: an item has one image, so ours would replace the system's
  - Settings, Close Macrospace, Find and Stop get no system icon on this Mac, so the table's symbol stands
- **Ticked items stay plain:** a mode chosen from several (Visible Items' filters, the transcript modes, View › Viewer and Editor with their ⌥ alternates) shows its tick, not an icon
  - an on/off toggle (Keep Awake, Receive Mail) is not a mode, and keeps its icon


## The list

Context menus use the same symbol as the menu bar's item of the same title; items only in a context menu are listed under it.


### App menu

| Item      | Symbol      |
| --------- | ----------- |
| Settings… | `gearshape` |


### File

| Item                           | Symbol                     |
| ------------------------------ | -------------------------- |
| New Macrospace…                | none                       |
| New Microspace…                | none                       |
| New Window                     | `macwindow.badge.plus`     |
| New Folder                     | `folder.badge.plus`        |
| New Text File                  | `doc.badge.plus`           |
| New Scratch Note               | `note.text.badge.plus`     |
| Open Macrospace or Microspace… | none                       |
| Open in Navigation Panel       | `list.bullet.indent`       |
| Open in Content Panel          | `rectangle.split.3x1`      |
| Open Panel in New Window       | `macwindow.on.rectangle`   |
| Open With ▸                    | `arrow.up.forward.app`     |
| Close Column, Close Tab        | `xmark`                    |
| Close Macrospace               | none                       |
| Refresh Macrospace             | `arrow.clockwise`          |
| Share Macrospace…              | `qrcode`                   |
| Show in Finder                 | `folder`                   |
| Show Original                  | `arrowshape.turn.up.right` |
| Rename…                        | `pencil`                   |
| Duplicate                      | `plus.square.on.square`    |
| Add to Favourites              | `star`                     |
| Remove from Favourites         | `star.slash`               |
| Move to Bin                    | `trash`                    |
| Archive                        | `archivebox`               |
| Remove from Window             | `minus.circle`             |


### View and Go

| Item                             | Symbol                       |
| -------------------------------- | ---------------------------- |
| Show or Hide Favourites          | `sidebar.left`               |
| Show or Hide Navigation          | `list.bullet.indent`         |
| Show or Hide Services            | none                         |
| Visible Items ▸                  | `line.3.horizontal.decrease` |
| Show or Hide Hidden Files        | none                         |
| Column View, Tab View            | none (ticked)                |
| Viewer, Open in Viewer           | none (ticked)                |
| Editor, Open in Editor           | none (ticked)                |
| Show or Hide Conversation        | `bubble.left`                |
| Formatted, Plain Text Transcript | none (ticked)                |
| Wrap Lines                       | none (ticked)                |
| Back                             | `chevron.left`               |
| Forward                          | `chevron.right`              |


### Agent

| Item                             | Symbol           |
| -------------------------------- | ---------------- |
| New Agent                        | `sparkles`       |
| New Scratch Agent                | none             |
| New Shell, New Unsandboxed Shell | `terminal`       |
| Start                            | `play`           |
| Restart                          | `restart`        |
| Sleep                            | `moon.zzz`       |
| Wake                             | `sun.max`        |
| Stop After This Turn             | `stop.circle`    |
| Carry On                         | `play.circle`    |
| Stop Now                         | `stop.fill`      |
| Sleep Idle Agents                | `powersleep`     |
| Keep Awake                       | `cup.and.saucer` |
| Receive Mail                     | `envelope`       |
| Attach to File, Attach Agent ▸   | `paperclip`      |
| Detach from File                 | none             |


### Window and Help

| Item                             | Symbol       |
| -------------------------------- | ------------ |
| Show Next Tab, Show Previous Tab | none         |
| Scratch Macrospace               | none         |
| FXMacroscope Help                | the system's |
| Release Notes                    | none         |


### Context menus only

| Item           | Symbol                  |
| -------------- | ----------------------- |
| New Agent Here | `sparkles`              |
| Close Shell    | `xmark`                 |
| Copy Command   | `doc.on.doc`            |
| Open Link      | `arrow.up.right.square` |
| Copy Link      | `link`                  |


## Edge cases

- **Edit's own items** (Indent, Outdent, the transformations, Copy Whole Transcript): plain; Copy Whole Transcript is Copy's alternate, so it takes Copy's system icon if AppKit gives one
- **A retitled item** (Add or Remove from Favourites, Show or Hide …) changes its symbol with its title where the list gives two
- **A symbol that doesn't resolve** is a bug: a test checks that every symbol in the table exists
- **An item the system decorates** keeps the system's icon even when the table names one: the code checks before setting its own


## Build notes

- **One table:** `RowCommand.symbol` (`App/MenuSymbols.swift`)
  - `MenuSymbols.menuBarCommands` maps a menu bar action to its row command, so both share a symbol
  - `MenuSymbols.menuBarOnly` holds the menu bar's items with no row command
- **Where it is set:**
  - the menu bar: `MenuSymbols.decorate(bar)` walks the built bar once, at the end of `MainMenu.build`
  - a retitled item (Add or Remove from Favourites) is decorated again as it is validated
  - a row's AppKit menu: `RowMenuBuilder.menuItem(for:)`
  - a row's or a link's SwiftUI menu: `PlanEntryLabel` (a `Label`), in `PlanMenuItems` and `LinkPlanItems`
- **The system's icon:** `MenuSymbols.hasSystemImage` puts a bare item of the same title and action in a throwaway menu and reads its `image`; when AppKit gave it one, ours is not set
- **Tests:** `MenuSymbolsTests` checks the tables inside the sandbox; `OutsideMenuSymbolsSnapshotTests` draws each menu into `docs/screenshots/menu-item-icons/` for the check by eye, at the regression run
