import AppKit
import MacroHarness
import MacsModel
import MacsSharedSwiftUI
import MacsTerminal
import MicroProtocol
import Observation
import SwiftUI

// An agent's panels as tabs (S9 part B, backlog 044850; macs-9's slots): the tabs of one
// agent's bar and which is in front. The arrangement itself is the window's `LayoutBook`'s.

/// One tab of an agent's bar in Tabs, in their order: the columns of the item's row
/// (153923), the conversation's column as the main column's tabs (the conversation, or the
/// shell selected in its place, then a file agent's View and Edit). Exactly what Columns
/// shows.
enum PanelTab: Hashable, Sendable {
  /// The main column: the agent's conversation, or the shell row selected.
  case conversation
  case file(ViewerSession.Kind)
  /// A column of the item's row other than the conversation's, by its index in the row:
  /// Tool Calls, a shell, a viewer (153923).
  case row(Int)

  /// A file's View or Edit tab.
  var isFile: Bool {
    if case .file = self { true } else { false }
  }

  /// A row column's tab: its index in the row.
  var row: Int? {
    if case .row(let index) = self { index } else { nil }
  }
}

/// Which of an agent's tabs is in front, per pane, in memory only: the conversation at
/// first. The pure helpers say what a bar shows and where the front goes, for the views
/// and the tests alike.
@MainActor
@Observable
final class PanelFront {
  var tab: PanelTab = .conversation
  /// An arrangement chosen before the agent's key was known (a new agent's first
  /// moments): it stands until the key arrives, and is saved then (`AgentPanels`).
  var unsavedArrangement: PanelArrangement?
  /// Tool Calls shown or hidden before the agent's key was known, saved as the
  /// arrangement is.
  var unsavedToolCalls: Bool?
  /// Tool Calls, not the file, is in front of a file agent's right side.
  var rightIsToolCalls = false
  /// The panels of the window whose deck shows the pane (`ProtocolPane.windowPanels`).
  var window: WindowPanels?
  /// The layouts of the window the agent belongs to, where its arrangement is kept; set
  /// as its shells are wired (`AppModel.wireShells`).
  @ObservationIgnored weak var layouts: LayoutBook?

  /// A tab closed (a file tab): the front moves on if it was that tab.
  func closed(_ closed: PanelTab, leaving tabs: [PanelTab]) {
    tab = Self.front(afterClosing: closed, front: tab, leaving: tabs)
  }

  /// Show Next Panel (`step` 1) or Show Previous Panel (-1).
  func step(_ step: Int, in tabs: [PanelTab]) {
    tab = Self.front(stepping: step, from: tab, in: tabs)
  }

  // MARK: Pure

  /// The bar's tabs in order: the item's row (`row`, its columns' contents; nil with no
  /// key, no row), its conversation's column as the main column and the file's tabs, every
  /// other column a `.row` tab. An asleep file agent (no pane) has no conversation tab, and
  /// no row.
  static func tabs(
    conversation: Bool, files: [ViewerSession.Kind] = [], row: [RowColumn.Content]? = nil
  ) -> [PanelTab] {
    let own: [PanelTab] = (conversation ? [.conversation] : []) + files.map { .file($0) }
    var tabs: [PanelTab] = []
    if conversation, let row {
      for (index, content) in row.enumerated() {
        if content == .conversation { tabs += own } else { tabs.append(.row(index)) }
      }
      if !row.contains(.conversation) { tabs = own + tabs }
    } else {
      tabs = own
    }
    return tabs
  }

  /// Where the front goes when `closed` goes: nowhere unless it was in front; then a
  /// file's tab goes to the file's other tab, if there is one, else the conversation;
  /// anything else, the conversation. When the bar has no conversation tab, its first tab.
  /// (A row column's close moves the row's front itself: `ItemRow.close(at:)`.)
  static func front(afterClosing closed: PanelTab, front: PanelTab, leaving tabs: [PanelTab])
    -> PanelTab
  {
    guard closed == front else { return front }
    if closed.isFile, let right = tabs.first(where: { $0 != closed && $0.isFile }) {
      return right
    }
    return tabs.contains(.conversation) ? .conversation : tabs.first ?? .conversation
  }

  /// The tab `step` places after `front` in `tabs`, wrapping at either end; the first tab
  /// when `front` isn't in the bar.
  static func front(stepping step: Int, from front: PanelTab, in tabs: [PanelTab]) -> PanelTab {
    guard !tabs.isEmpty else { return front }
    guard let index = tabs.firstIndex(of: front) else { return tabs[0] }
    let count = tabs.count
    return tabs[((index + step) % count + count) % count]
  }

  /// Which of the pane's two sides show: in Columns, the conversation and the right side
  /// when it isn't hidden (`rightShown`); in Tabs, only the one in front, and neither
  /// while another column of the row is (it is drawn in the pane's place).
  static func visible(arrangement: PanelArrangement, front: PanelTab, rightShown: Bool = true)
    -> (conversation: Bool, right: Bool)
  {
    switch arrangement {
    case .columns: (true, rightShown)
    case .tabs:
      switch front {
      case .conversation: (true, false)
      case .file: (false, true)
      case .row: (false, false)
      }
    }
  }
}

/// One agent's panels as its pane view and the View menu see them: its tabs, the one in
/// front, its arrangement, and the ways to change them. Built on demand from the pane (a
/// folder agent's) or the file's sessions (a file agent's), whose own state stays the
/// truth for the file (its `frontKind`). The item's row (153923) says which of its columns
/// is in front; with the conversation's in front, `PanelFront.tab` says which of the main
/// column and the file is.
@MainActor
struct AgentPanels {
  /// The agent's pane: its conversation, front tab and shells. Nil for a file with no
  /// agent (a remote microspace's).
  let pane: ProtocolPane?
  /// A file agent's first session (its row, its agent); nil for a folder agent.
  let viewer: ViewerSession?
  /// The file's sessions, View then Edit; empty for a folder agent.
  let files: [ViewerSession]
  /// The panels of the window showing the agent (its shells' terminals, the strip's
  /// tabs); nil for an agent of no window.
  var window: WindowPanels?
  /// Where the arrangement is kept, given outright (the tests); else the agent's window's.
  var layouts: LayoutBook?

  /// The layouts the arrangement is read from and saved to; nil (Columns, unsaved) for
  /// an agent of no window.
  var book: LayoutBook? { layouts ?? holder?.layouts ?? window?.layouts }

  /// A folder agent's panels, in its deck's window, with that window's slots (the deck
  /// hands the pane its window's panels).
  static func folder(_ pane: ProtocolPane) -> AgentPanels {
    AgentPanels(pane: pane, viewer: nil, files: [], window: pane.windowPanels)
  }

  /// As `folder(_:)`, given the window's panels outright.
  static func folder(_ pane: ProtocolPane, window: WindowPanels?) -> AgentPanels {
    AgentPanels(pane: pane, viewer: nil, files: [], window: window)
  }

  /// A file's panels; `pane` is the attached agent's beside it (084222), nil with none
  /// (103935: its Start box is in the conversation's place).
  static func file(
    _ viewer: ViewerSession, files: [ViewerSession], window: WindowPanels? = nil,
    pane: ProtocolPane? = nil
  ) -> AgentPanels {
    AgentPanels(
      pane: pane, viewer: viewer, files: files.isEmpty ? [viewer] : files, window: window)
  }

  var shells: FolderShells? { pane?.shells }

  /// The item's row (153923), as saved; nil with no key (no row before the key arrives).
  var row: ItemRow? {
    guard let key = layoutKey, let book else { return nil }
    return book.row(for: key.item)
  }

  /// The content of row tab `tab`'s column; nil for another tab, or one out of the row.
  func content(of tab: PanelTab) -> RowColumn.Content? {
    guard let index = tab.row, let row, row.columns.indices.contains(index) else { return nil }
    return row.columns[index].content
  }

  /// The shell the main column shows in the conversation's place: the window's shell row
  /// selected, when it is this agent's and not a column of its row (one place per shell).
  /// An agent with no key yet has no row: its shell may show in a slot, so not here too.
  var mainShell: String? {
    guard let window, let place = window.selectedShell, let id = pane?.agentID,
      place.owner == id, window.slot(of: place) == nil
    else { return nil }
    if let key = layoutKey,
      row?.index(of: .shell(microspace: key.microspace, stamp: key.stamp, name: place.name)) != nil
    {
      return nil
    }
    return place.name
  }

  /// Where the front tab is kept: the agent's pane, else (a file with no agent) the file's
  /// first session.
  var holder: PanelFront? { pane?.panelFront ?? viewer?.panelFront }

  /// The bar has a conversation tab: a folder agent always; a file only while its attached
  /// agent is shown beside it (103321), else the file is alone.
  var hasConversation: Bool { pane != nil }

  /// The panel is drawn as Tabs. A file alone has no tab bar, whatever arrangement it was
  /// saved in (103321): `arrangement` is already Columns then.
  var drawsTabs: Bool { arrangement == .tabs }

  /// The bar's title for the main column: the file's name, or the agent's as its row
  /// shows it; with a shell there, the shell's after it.
  var title: String {
    let name = viewer?.name ?? pane?.panelTitle?() ?? ""
    guard let shell = mainShell else { return name }
    return ShellLabelView.title(agent: name, name: shell, label: shells?.shell(shell)?.label)
  }

  /// The agent's own progress (`set-progress`), beside its name, from its pane: a file's
  /// attached agent's; none with no agent.
  var progress: HarnessAgentProgress? { pane?.panelProgress?() }

  var tabs: [PanelTab] {
    PanelFront.tabs(
      conversation: hasConversation, files: viewer == nil ? [] : files.map(\.kind),
      row: row?.columns.map(\.content))
  }

  // MARK: Tool Calls

  /// The agent's Tool Calls shows (design 133730), a column of its row (153923): a choice
  /// made before the key arrived, else the row's; never without a pane to read the calls
  /// from.
  var toolCallsShown: Bool {
    guard pane != nil else { return false }
    return holder?.unsavedToolCalls ?? (row?.index(of: .toolCalls) != nil)
  }

  /// Tool Calls' tab: its column's in the row; nil while it shows in none.
  var toolCallsTab: PanelTab? {
    guard pane != nil else { return nil }
    return row?.index(of: .toolCalls).map { .row($0) }
  }

  /// Shows Tool Calls and brings it to the front: of the row in Tabs, of a file's right
  /// side in Columns.
  func showToolCalls() {
    guard pane != nil else { return }
    setToolCallsShown(true)
    if let tab = toolCallsTab { select(tab) } else { holder?.rightIsToolCalls = true }
  }

  /// Hides Tool Calls, as its tab's ✕ closes it: its column leaves the row, whose front
  /// moves left if it was in front.
  func hideToolCalls() {
    setToolCallsShown(false)
    holder?.rightIsToolCalls = false
  }

  /// The header's button: shows Tool Calls when hidden, else hides it.
  func toggleToolCalls() {
    if toolCallsShown { hideToolCalls() } else { showToolCalls() }
  }

  /// Adds Tool Calls' column just right of the conversation's (`ItemRow.toolCallsIndex`), or closes it;
  /// before the key, kept on the pane.
  private func setToolCallsShown(_ shown: Bool) {
    guard let key = layoutKey, let book else {
      holder?.unsavedToolCalls = shown
      return
    }
    holder?.unsavedToolCalls = nil
    var row = book.row(for: key.item)
    let index = row.index(of: .toolCalls)
    if shown, index == nil {
      // Just right of the conversation (124023); the front stays on its column.
      let at = row.toolCallsIndex
      row.columns.insert(RowColumn(.toolCalls), at: at)
      if let front = row.front, front >= at { row.front = front + 1 }
    } else if !shown, let index {
      row.close(at: index)
    } else {
      return
    }
    book.setRow(row, for: key.item)
  }

  /// The Tool Calls side's width in Columns (a folder agent's); nil is the default.
  var toolCallsWidth: Double? { book?.toolCallsWidth(for: layoutKey) }

  func setToolCallsWidth(_ width: Double?) { book?.setToolCallsWidth(width, for: layoutKey) }

  /// The file's tab in front among View and Edit; the first shown when that tab is left
  /// out (an editor in a column, macs-29).
  var frontFileKind: ViewerSession.Kind? {
    guard let viewer else { return nil }
    return files.first { $0.kind == viewer.frontKind }?.kind ?? files.first?.kind ?? viewer.kind
  }

  /// The right side's tab: Tool Calls while it shows and is in front of the right side (a
  /// folder agent's has nothing else), else the file's in front; nil for a folder agent
  /// with Tool Calls hidden.
  var rightFront: PanelTab? {
    if let tab = toolCallsTab, viewer == nil || holder?.rightIsToolCalls == true { return tab }
    return frontFileKind.map { .file($0) }
  }

  /// The tab in front: the row's front column, the item's in every window; with the
  /// conversation's column in front, the pane's own front tab (the main column, a file's),
  /// resolved against the tabs the bar has now: a front that left the
  /// bar without a close (the agent fell asleep) falls back as a close would.
  var front: PanelTab {
    if let row, row.columns.indices.contains(row.frontIndex),
      row.columns[row.frontIndex].content != .conversation
    {
      return .row(row.frontIndex)
    }
    let tabs = tabs
    guard let holder else { return frontFileKind.map { .file($0) } ?? tabs.first ?? .conversation }
    var tab = holder.tab
    if tab.row != nil { tab = .conversation }
    if !tabs.contains(tab) { tab = PanelFront.front(afterClosing: tab, front: tab, leaving: tabs) }
    if tab.isFile { return frontFileKind.map { .file($0) } ?? tab }
    return tabs.contains(tab) ? tab : frontFileKind.map { .file($0) } ?? .conversation
  }

  /// Brings `tab` to the front: a row column's in the item's row (every window's), any
  /// other's as the conversation's column in front of the row; the file's through its own
  /// state; Tool Calls in front of a file's right side.
  func select(_ tab: PanelTab) {
    switch tab {
    case .conversation: break
    case .file(let kind):
      viewer?.frontKind = kind
      holder?.rightIsToolCalls = false
    case .row:
      if content(of: tab) == .toolCalls { holder?.rightIsToolCalls = true }
    }
    if tab.row == nil { holder?.tab = tab }
    setRowFront(tab.row)
  }

  /// The row's front: column `index`, or the conversation's (nil). Nothing with no key. An
  /// editor whose tab it leaves saves (the window's `onRowFrontChanged`, macs-11).
  private func setRowFront(_ index: Int?) {
    guard let key = layoutKey, let book else { return }
    var row = book.row(for: key.item)
    let front = index.flatMap { row.columns.indices.contains($0) ? $0 : nil }
    let now = row.columns.indices.contains(row.frontIndex) ? row.frontIndex : nil
    let wanted = front ?? row.index(of: .conversation)
    guard wanted != now else { return }
    row.front = front
    book.setRow(row, for: key.item)
    window?.onRowFrontChanged?()
  }

  /// Show Next Panel (1) or Show Previous Panel (-1): every tab in Tabs; in Columns the
  /// file's tabs only (every other column shows).
  func step(_ step: Int) {
    let all = steppable
    guard !all.isEmpty else { return }
    select(PanelFront.front(stepping: step, from: front, in: all))
  }

  /// The tabs `step` walks.
  var steppable: [PanelTab] { arrangement == .tabs ? tabs : tabs.filter(\.isFile) }

  /// Show Next Panel and Show Previous Panel have somewhere to go.
  var canStep: Bool { !steppable.isEmpty }

  // MARK: Arrangement

  var layoutKey: AgentLayoutKey? { pane?.layoutKey?() }

  /// Columns or Tabs as saved: a choice made before the key arrived, else the item's layout's.
  var savedArrangement: PanelArrangement {
    holder?.unsavedArrangement ?? book?.arrangement(for: layoutKey) ?? .columns
  }

  /// The arrangement everything reads: the saved choice, except that a file alone, with no
  /// conversation to tab to, is always Columns (103321). The saved choice stays as it was.
  var arrangement: PanelArrangement {
    savedArrangement == .tabs && !hasConversation ? .columns : savedArrangement
  }

  func setArrangement(_ arrangement: PanelArrangement) {
    if let key = layoutKey, let book {
      book.set(arrangement, for: key)
      holder?.unsavedArrangement = nil
    } else {
      holder?.unsavedArrangement = arrangement
    }
  }

  /// Saves a choice made before the key arrived, once it has (the pane views call it as
  /// the key changes), Tool Calls shown or hidden among it. A saved front needs no
  /// restoring: it is the row's.
  func saveUnsavedArrangement() {
    guard let key = layoutKey, let book else { return }
    if let arrangement = holder?.unsavedArrangement {
      book.set(arrangement, for: key)
      holder?.unsavedArrangement = nil
    }
    // Tool Calls turned on before the key: `toolCallsShown` is true, but there is no row
    // to hold its column or tab yet. The column joins the row here, at its end, without
    // coming to the front. A fresh agent's key comes within a second or so, so the gap is
    // brief and accepted (reviewer, 103751).
    if let shown = holder?.unsavedToolCalls { setToolCallsShown(shown) }
  }

  // MARK: Focus

  /// The keyboard goes to the tab in front, in Tabs: the conversation's composer, or the
  /// terminal of a shell in front (the main column's, or any agent's in the row); a file's or a viewer's
  /// tab takes it from whatever had it (a composer now hidden, so typing never goes to a
  /// hidden composer), and the view takes it on a click.
  func focusFront() {
    switch front {
    case .conversation:
      if let name = mainShell, let shells {
        Self.resignKeyboard(inside: viewer == nil ? pane?.view : nil)
        shells.terminal(name).focus()
      } else {
        pane?.transcript.requestFocus()
      }
    case .row:
      Self.resignKeyboard(inside: viewer == nil ? pane?.view : nil)
      if case .shell(let microspace, let stamp, let name)? = content(of: front),
        let terminal = rowShellTerminal(microspace: microspace, stamp: stamp, name: name)
      {
        terminal.focus()
      }
    // A folder agent's pane is a view of its own (the deck's): only a keyboard inside it
    // is taken. A file agent's transcript is drawn in the file's pane, so the key window's.
    case .file: Self.resignKeyboard(inside: viewer == nil ? pane?.view : nil)
    }
  }

  /// The live terminal of a row's shell column, whichever agent owns it (another agent's
  /// shell can sit in the row): the window's open shell of that name whose agent has the
  /// column's key, as `AppModel.rowShell` finds it. Nil while it isn't open.
  func rowShellTerminal(microspace: String, stamp: String, name: String) -> ShellTerminal? {
    guard let window else { return nil }
    let key = AgentLayoutKey(microspace: microspace, stamp: stamp)
    for case .shell(let place)? in window.slots where place.name == name {
      let owner = place.owner == pane?.agentID ? layoutKey : window.agentPane?(place.owner)?.layoutKey?()
      if owner == key { return window.terminal(place) }
    }
    return nil
  }

  /// The window's first responder resigns, when it is inside `view` (in `view`'s window);
  /// with no view, the key window's does.
  static func resignKeyboard(inside view: NSView?) {
    guard let view else {
      NSApp?.keyWindow?.makeFirstResponder(nil)
      return
    }
    guard let window = view.window, let responder = window.firstResponder as? NSView,
      responder.isDescendant(of: view)
    else { return }
    window.makeFirstResponder(nil)
  }
}

/// The bar of an agent in Tabs (S9 part B), full width at `ColumnHeaderLook.height`: the
/// main column's tab, the file's, the slots'. The arrangement switch is the toolbar's.
/// The Tabs bar where SwiftUI still lays the pane out (a file agent's pane, until macs-5):
/// the AppKit `PanelTabStrip`, which the folder pane holds directly.
struct PanelTabBar: NSViewRepresentable {
  let panels: AgentPanels
  /// The conversation's tab's pop-out (F3 of the part 3 review): the agent into a window
  /// of its own; nil where it can't go (in its window already).
  var popOutConversation: (() -> Void)? = nil

  func makeNSView(context: Context) -> PanelTabStrip {
    PanelTabStrip(panels: panels, popOutConversation: popOutConversation)
  }

  func updateNSView(_ strip: PanelTabStrip, context: Context) {
    strip.update(panels: panels, popOutConversation: popOutConversation)
  }

  static func dismantleNSView(_ strip: PanelTabStrip, coordinator: ()) {
    strip.tearDown()
  }

  /// The bar's width is what it is offered, its height the header's. Left to AppKit's
  /// priorities, SwiftUI took the strip for as flexible in height as the pane below it, and
  /// gave each half of the window (item 104659).
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelTabStrip, context: Context)
    -> CGSize?
  {
    Self.size(for: proposal)
  }

  static func size(for proposal: ProposedViewSize) -> CGSize {
    CGSize(width: proposal.width ?? 0, height: ColumnHeaderLook.height)
  }

  /// A file's tab: its name when it is the only one, else View or Edit (the human, 16 Nov).
  static func fileTitle(of file: ViewerSession, among files: [ViewerSession]) -> String {
    guard files.count > 1 else { return file.name }
    return file.kind == .editor ? "Edit" : "View"
  }
}

/// Switches the selected item between Columns and Tabs: the toolbar's button at the far
/// right (design 5, D6; it was at the right of column 2's header). Greyed out with no
/// item that has a conversation to arrange (Macromail, the Audit trail, nothing).
struct PanelArrangementButton: View {
  let panels: AgentPanels?

  var body: some View {
    let arrangement = panels?.arrangement ?? .columns
    Button {
      panels?.setArrangement(arrangement == .tabs ? .columns : .tabs)
    } label: {
      Image(systemName: Self.symbol(arrangement))
    }
    .disabled(!Self.enabled(panels))
    .help(Self.enabled(panels) ? Self.help(arrangement) : Self.nothingToArrange)
    .accessibilityLabel(Self.help(arrangement))
  }

  /// Whether there is anything to arrange: an item with a conversation.
  static func enabled(_ panels: AgentPanels?) -> Bool {
    panels?.hasConversation == true
  }

  /// The button's symbol in `arrangement`: what a click switches to.
  static func symbol(_ arrangement: PanelArrangement) -> String {
    arrangement == .tabs ? "rectangle.split.3x1" : "rectangle.stack"
  }

  /// The tooltip while greyed: a file alone has no agent beside it (103321).
  static let nothingToArrange = "Nothing to arrange: no agent beside this file"

  static func help(_ arrangement: PanelArrangement) -> String {
    arrangement == .tabs ? "Column View" : "Tab View"
  }
}

extension View {
  /// A child kept in the tree while another is in front: drawn, hit and read only when
  /// `shown`.
  func panelShown(_ shown: Bool) -> some View {
    opacity(shown ? 1 : 0)
      .allowsHitTesting(shown)
      .accessibilityHidden(!shown)
  }
}
