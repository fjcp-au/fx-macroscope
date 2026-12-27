import AppKit
import MacroHarness
import MacsTerminal
import Observation
import SwiftUI

/// A folder agent's pane in AppKit (AppKit 3, item 113357): what the deck holds, a plain
/// `NSView` with no hosting view over the transcript, so a pointer over the pane costs no
/// more than one at rest.
///
/// - **The top:** in Columns, the conversation's header (`PaneHeaderView`), unless a shell
///   of this agent's is in the main column (`AgentPanels.mainShell`), which brings its own
///   header. In Tabs, nothing: the row's bar names the pane (`ItemRowView`, 153923).
/// - **The conversation:** `AgentPaneBodyView`, the transcript and the bottom bar; kept
///   while a shell is in front, hidden.
/// - **The main column's shell:** over the conversation, still SwiftUI (`MainShellView`, in
///   an island of its own).
///
/// The agent's Tool Calls and its shells are columns of the item's row, drawn by the row
/// (153923), not by the pane.
///
/// It is shown while the deck or column holding this view says so (`PaneVisibility`):
/// another window's view of the same pane (macs-17) has its own, so a view out of sight
/// does no work and never takes the shell's terminal view in its window from where that
/// window shows it (`ShellTerminalHost`).
///
/// Each view keeps its own window's panels (`windowPanels`, 002410): two windows showing
/// the agent each draw with their own slots and main column's shell.
@MainActor
final class FolderPaneView: NSView, ComposerFocusScope {
  let pane: ProtocolPane
  /// The panels of the window this view draws in, observed.
  private let place = PaneWindowPlace()
  private let conversation: AgentPaneBodyView
  private let separator = PaneSeparator()
  private var header: PaneHeaderView?
  private var shellIsland: PaneIslandHostingView<FolderShellIsland>?
  /// What the last apply showed, to tell what changed.
  private var last: Shown?
  private var isTornDown = false

  /// What the pane shows, compared between applies.
  private struct Shown: Equatable {
    var arrangement: PanelArrangement
    var front: PanelTab
    var shell: String?
    var layoutKey: AgentLayoutKey?
    var isShown: Bool
  }

  init(pane: ProtocolPane) {
    self.pane = pane
    // A new view is no holder's yet: hidden, once holders have spoken.
    let visibility = pane.visibility
    conversation = AgentPaneBodyView(
      pane: pane, shown: visibility.shownViews == nil && visibility.isShown)
    super.init(frame: .zero)
    addSubview(separator)
    addSubview(conversation)
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
    pane.onCloseViews { [weak self] in self?.tearDown() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Whether this view of the pane is on screen: while its deck or column shows it.
  var isShown: Bool { pane.visibility.isShown(self) }

  /// The panels of the window this view draws in, for its slots' tabs and the main
  /// column's shell: handed over by the deck or column holding it
  /// (`ProtocolPane.setWindowPanels`). Each window's view has its own (002410): kept on the
  /// pane, two windows' decks overwrote each other's on every update, so both windows
  /// redrew without end and flickered.
  var windowPanels: WindowPanels? {
    get { place.window }
    set { if place.window !== newValue { place.window = newValue } }
  }

  /// The agent's panels as this view's window sees them.
  private var panels: AgentPanels { AgentPanels.folder(pane, window: place.window) }

  /// The conversation (tests, and the keyboard's way in).
  var conversationView: AgentPaneBodyView { conversation }

  /// Nil: the row draws the Tabs bar (153923). Kept until the tests that read it are
  /// rewritten on the row's bar (`PaneTabsLayoutTests`, `TwoWindowsOneAgentTests`).
  var tabStrip: PanelTabStrip? { nil }

  /// The conversation's header, while the pane shows Columns (tests).
  var headerView: PaneHeaderView? { header }

  /// The strip column's chrome while a strip column holds this view (044915, through
  /// `ColumnPaneContainer`): the header's close and title drag. Nil in the deck.
  var columnChrome: ColumnChrome? {
    didSet { header?.chrome = columnChrome }
  }

  /// The least width of the conversation's column in the row (`ItemRowView`).
  static let conversationLeast: CGFloat = 280

  /// The old Tool Calls side's widths: unused since Tool Calls became a column of the row
  /// (153923). They go with `PanelFrontTests`' test of them.
  static let toolCallsDefaultWidth: CGFloat = 360
  static let toolCallsLeast: CGFloat = 200

  static func toolCallsWidth(saved: Double?, in width: CGFloat) -> CGFloat {
    let wanted = saved.map { CGFloat($0) } ?? toolCallsDefaultWidth
    let most = max(toolCallsLeast, width - conversationLeast)
    return min(max(wanted, toolCallsLeast), most)
  }

  /// The pane is going (its view dismantled, or the app dropping the pane,
  /// `ProtocolPane.closeViews`): its parts stop observing, and the transcript saves its
  /// place. Once.
  func tearDown() {
    guard !isTornDown else { return }
    isTornDown = true
    header?.tearDown()
    conversation.tearDown()
  }

  override var isFlipped: Bool { true }

  private func apply() {
    let panels = self.panels
    let arrangement = panels.arrangement
    let tabs = arrangement == .tabs
    let front = panels.front
    let shell = panels.mainShell
    // A shell in the main column covers the conversation.
    let covered = shell != nil
    let shown = Shown(
      arrangement: arrangement, front: front, shell: shell,
      layoutKey: panels.layoutKey, isShown: isShown)
    // The row hides the whole column when another tab is in front (`panelShown`), so the
    // pane itself always shows its conversation.
    let showsHeader = !tabs && !covered
    showHeader(showsHeader)
    separator.isHidden = !showsHeader
    conversation.show(pane, shown: shown.isShown && !covered)
    conversation.isHidden = covered
    showShell(shell, panels: panels, shown: shown.isShown, visible: true)
    needsLayout = true

    let before = last
    last = shown
    // What follows writes state or moves the keyboard: a turn later, out of the observing.
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.isTornDown else { return }
      self.react(from: before, to: shown, panels: panels)
    }
  }

  /// The arrangement saved for a new layout key; the keyboard following the front, the
  /// main column's shell, and a switch to Tabs (which may hide what has the keyboard).
  private func react(from before: Shown?, to now: Shown, panels: AgentPanels) {
    if before?.layoutKey != now.layoutKey || before == nil { panels.saveUnsavedArrangement() }
    guard let before, now.isShown else { return }
    let tabs = now.arrangement == .tabs
    if (tabs && before.front != now.front) || before.shell != now.shell
      || (tabs && before.arrangement != now.arrangement)
    {
      panels.focusFront()
    }
  }

  private func showHeader(_ showsHeader: Bool) {
    // The pane holds this view already (`ProtocolPane.view`), so the closures may hold it.
    let pane = pane
    let place = place
    if showsHeader {
      if header == nil {
        let header = PaneHeaderView {
          PaneHeaderView.Content(
            title: pane.panelTitle?() ?? "", symbol: pane.panelSymbol?() ?? SidebarSymbols.agent,
            progress: pane.panelProgress?(),
            popOut: pane.panelPopOut?(place.window) ?? nil,
            home: pane.panelHome?() ?? nil,
            toolCallsShown: AgentPanels.folder(pane, window: place.window).toolCallsShown,
            toggleToolCalls: { AgentPanels.folder(pane, window: place.window).toggleToolCalls() })
        }
        header.chrome = columnChrome
        addSubview(header)
        self.header = header
      }
    } else if let header {
      header.tearDown()
      header.removeFromSuperview()
      self.header = nil
    }
  }

  private func showShell(_ shell: String?, panels: AgentPanels, shown: Bool, visible: Bool) {
    guard let shell else {
      shellIsland?.removeFromSuperview()
      shellIsland = nil
      return
    }
    let root = FolderShellIsland(pane: pane, name: shell, panels: panels, shown: shown && visible)
    if let shellIsland {
      shellIsland.rootView = root
    } else {
      let island = PaneIslandHostingView(rootView: root)
      island.sizingOptions = []
      addSubview(island)
      shellIsland = island
    }
    shellIsland?.isHidden = !visible
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    var top: CGFloat = 0
    if let header {
      header.frame = NSRect(x: 0, y: 0, width: width, height: ColumnHeaderLook.height)
      top = ColumnHeaderLook.height
    }
    if !separator.isHidden {
      separator.frame = NSRect(x: 0, y: top, width: width, height: 1)
      top += 1
    }
    let rest = NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top))
    conversation.frame = rest
    shellIsland?.frame = rest
  }
}

/// The panels of the window a `FolderPaneView` draws in, observed by its parts.
@MainActor
@Observable
final class PaneWindowPlace {
  var window: WindowPanels?
}

/// The main column's shell over the conversation: SwiftUI's `MainShellView`, in an island
/// of the AppKit pane, with `paneShown` from the pane.
struct FolderShellIsland: View {
  let pane: ProtocolPane
  let name: String
  let panels: AgentPanels
  let shown: Bool

  var body: some View {
    MainShellView(
      pane: pane, name: name, agent: pane.panelTitle?() ?? "", window: panels.window,
      showInSide: {
        guard let id = pane.agentID else { return }
        panels.window?.onShowInSide?(ShellPlace(owner: id, name: name))
      }
    )
    .environment(\.paneShown, shown)
  }
}
