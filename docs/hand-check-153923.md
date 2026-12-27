# Hand checks: each tree item keeps its own layout


- **What this is:** the checks to try by hand in a test build of backlog item 153923, before it goes to main.
- **The change:** the content area belongs to the item selected in the tree.
  - Every column in it is that item's: its conversation, its files, and any other agent opened beside it.
  - Nothing stays behind when the selection changes.
  - To keep something in view beside another item, open a second window.
- **How to read it:** each line says what to do, then (→) what you should see.


## Saved columns move to their item

- Launch the build on a macrospace that had columns open beside an agent in the last release → those columns now sit in that agent's row, after its own, in the same order.
- Look at which column was in front before → it is still in front.
- Select another item, then that agent again → its columns come back with it.
- Look beside the layout file → the old one is kept as a backup, its name ending `.before-153923`.


## No columns left behind

- Select an agent, open a file beside its conversation, then select another agent → the file goes, and only the second agent's own columns show.
- Select the first agent again → its file is back beside its conversation.
- Click empty space in the tree so nothing is selected → the content area is empty.
- Open a second agent's conversation beside the first agent's, then select another item → the second agent's column goes too, and comes back when you select the first agent again.


## One row per selected item

- Give agent A two files and agent B one, then go A → B → A → each shows its own columns, in its own order and widths.
- Set A to Tab View and B to Column View, then switch between them → each keeps its own.
- Select an agent with an SVG open beside it, then click the toolbar's columns/tabs button → it switches, as View › Tab View and Column View do.
- Select a file on its own, then click the button → nothing happens, since a file alone has no tabs.
- Close one of A's columns with its ✕, then select B and A again → it stays closed for A, and B is untouched.


## The conversation is a column

- Drag the edge of A's conversation column wider, then select B and A again → A's conversation keeps its new width, and B's keeps its own.
- Set A to Tab View → the conversation is one of the tabs, beside A's files.


## Two windows on one item

- Open File › New Window and select the same agent in both → both show the same columns, in the same order.
- Open a file in one window → it is a column in the other too.
- Close that column in one window → it is gone from both.
- Switch Tab View and Column View with the toolbar in one window, then with the View menu in the other → both windows follow each change.


## A viewer moving between windows: zoom and scroll

- With two windows on the same agent, in window one open a PDF or an SVG beside the agent, zoom in and scroll down → window two shows that column with the file's name only.
- Click window two to bring it to the front → the file moves there, at the same zoom and scroll, and window one now shows the name only.
- Click window one again → the file moves back, still at that zoom and scroll.


## Flipping a file between viewer and editor

- With a text file's viewer column in front, choose View › Editor → the same column becomes the editor, with no new column.
- Type a change, then choose View › Viewer → the change is saved, and the column shows the viewer with it.
- Hold ⌥ and choose View › Open in Editor → the editor opens in a new column instead, and the viewer stays.
- With two windows on the item, flip in one → the other flips too.


## An edit saved on leaving

- Type in an editor column without ⌘S, then click another column of the row → the editor saves (its header says Saved).
- Type again, then select another item in the tree → it saves.
- Select the item again → the editor is back, with the text as you left it.


## An attached agent's column

- Open a file that has an agent working on it, with the agent shown beside the file → the agent's column has no Edit button.
- Look at the file's own viewer column → its Edit button is still there.
