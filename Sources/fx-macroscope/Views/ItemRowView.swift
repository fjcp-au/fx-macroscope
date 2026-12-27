import AppKit
import MacroHarness
import MacsModel
import SwiftUI

/// The content panel: the selected item's one row of columns (153923). The conversation is a
/// column like any other: it has its own width, moves, and is a tab in Tabs.
///
/// - **The conversation** (`conversation`: the deck, the viewers and the placeholders) keeps
///   one place in the tree, first, whatever its column's place in the row: only its frame
///   moves, so its terminals and panes are never re-embedded.
/// - **The other columns** follow, keyed by what they show, so each keeps its view as the
///   row changes.
/// - **Where each goes** is `ItemRowLayout`'s: columns with dividers between, too narrow a
///   window spilling into tabs (D5), or Tabs under one bar.
/// - **No selection, or an item with no row** (Location, MCP Servers, Resuming): its pane
///   alone, the whole panel.
struct ItemRowView<Conversation: View>: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let conversation: () -> Conversation

  init(@ViewBuilder conversation: @escaping () -> Conversation) {
    self.conversation = conversation
  }
  /// The column whose divider is dragged, and the width it is dragged to, before it's kept.
  @State private var dragging: (column: Int, width: CGFloat)?
  /// The dragged column's width drawn when the press began.
  @State private var dragStart: CGFloat?
  /// The spilled tab in front (D5); nil: the host's own.
  @State private var spillFront: Int?
  /// The tree's spilled tab in front, by the path of the split that spilled (050702).
  @State private var treeSpill: [ContentTree.Path: RowColumn.Content] = [:]
  /// The tree as a divider drag has it so far, before it's kept.
  @State private var dragTree: ContentTree?
  /// The extent of the part before the dragged divider when the press began.
  @State private var treeDragStart: CGFloat?

  /// The height of the tab bar, with its line below.
  static var bar: CGFloat { ColumnHeaderLook.height + 1 }

  var body: some View {
    GeometryReader { proxy in
      // The reader's closure runs at layout, outside `body`: it sets the window again.
      model.within(window) { laidOut(size: proxy.size) }
    }
    // A spilled tab's index is the row's it was picked in: another item's row starts with
    // the host's own in front.
    .onChange(of: model.within(window) { model.selectedItemKey }) {
      spillFront = nil
      treeSpill = [:]
      dragTree = nil
    }
  }

  @ViewBuilder private func laidOut(size: CGSize) -> some View {
    if let tree = model.selectedTree {
      treeLaidOut(dragTree ?? tree, kept: tree, size: size)
    } else {
      rowLaidOut(size: size)
    }
  }

  @ViewBuilder private func rowLaidOut(size: CGSize) -> some View {
    // The row and its arrangement under one key (103817): a file beside its agent shows the agent's.
    let (row, tabs) = model.selectedRowLayout
    let least = row.columns.map { Self.least(of: $0.content) }
    let widths = row.columns.indices.map { index in
      dragging?.column == index ? dragging?.width : row.columns[index].width.map { CGFloat($0) }
    }
    let frames = ItemRowLayout.frames(
      widths: widths, least: least, tabs: tabs, front: row.frontIndex, spillFront: spillFront,
      total: size.width, height: size.height, divider: SideColumnLayout.divider, bar: Self.bar)
    let home = row.index(of: .conversation) ?? 0
    let mine = frames.columns.indices.contains(home) ? frames.columns[home] : ItemRowLayout.Column(
      rect: CGRect(origin: .zero, size: size), shown: true)
    ZStack(alignment: .topLeading) {
      conversation()
        .frame(width: mine.rect.width, height: mine.rect.height)
        .padding(.leading, mine.rect.minX)
        .padding(.top, mine.rect.minY)
        .environment(\.columnInTab, frames.tabs.contains(home))
        .panelShown(mine.shown)
      ForEach(Array(row.columns.enumerated()), id: \.element.content) { index, column in
        if column.content != .conversation, frames.columns.indices.contains(index) {
          let frame = frames.columns[index]
          RowColumnView(
            content: column.content, shown: frame.shown, inTab: frames.tabs.contains(index),
            close: column.pinned ? nil : { [model, window] in
              model.within(window) { model.closeRowColumn(at: index) }
            }
          )
          .frame(width: frame.rect.width, height: frame.rect.height)
          .background(ColumnsBackground.swiftUI)
          // macs-8: a click in the column makes it the one Close Column closes.
          .background(marker(for: column.content, shown: frame.shown))
          .overlay(alignment: .top) {
            // In Tabs the bar is the header: a tab has its own ✕.
            if !frames.tabs.contains(index) {
              RowColumnMenu(index: index, model: model, window: window)
                .frame(height: ColumnHeaderLook.height)
            }
          }
          .padding(.leading, frame.rect.minX)
          .padding(.top, frame.rect.minY)
          .panelShown(frame.shown)
        }
      }
      ForEach(frames.columns.indices, id: \.self) { index in
        if let x = frames.columns[index].divider {
          divider(at: index, widths: widths, least: least, frames: frames)
            .frame(height: size.height)
            .padding(.leading, x)
            .zIndex(1)
        }
      }
      if let bar = frames.tabBar {
        RowTabBar(tabs: tabModels(row: row, among: frames.tabs, front: frames.front, tabs: tabs))
          .frame(width: bar.width, height: ColumnHeaderLook.height)
          .overlay(alignment: .bottom) { Divider() }
          .padding(.leading, bar.minX)
          .zIndex(2)
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
  }

  /// The least height of a part of the tree (050702): the design's minimum leaf height, enough
  /// for a tab bar and a few lines.
  static var leastHeight: CGFloat { 120 }

  /// An item's own tree (050702): the same views as the row's, in the places the tree gives.
  /// Every content keeps one view, keyed by what it shows, so its terminals and panes are
  /// never re-embedded as the tree changes. `kept` is the saved tree; `tree` it with a divider
  /// drag in progress.
  @ViewBuilder private func treeLaidOut(_ tree: ContentTree, kept: ContentTree, size: CGSize)
    -> some View
  {
    let row = model.selectedRowLayout.row
    let result = ContentTreeLayout.layout(
      tree, size: size, divider: SideColumnLayout.divider, bar: Self.bar,
      least: { CGSize(width: Self.least(of: $0), height: Self.leastHeight) },
      spillFront: treeSpill)
    let home = result.frame(of: .conversation)
    let mine = home?.rect ?? CGRect(origin: .zero, size: size)
    let barred = Set(result.leaves.filter { $0.bar != nil }.flatMap(\.tabs))
    ZStack(alignment: .topLeading) {
      conversation()
        .frame(width: mine.width, height: mine.height)
        .padding(.leading, mine.minX)
        .padding(.top, mine.minY)
        .environment(\.columnInTab, barred.contains(.conversation))
        .panelShown(home?.shown ?? true)
      ForEach(Array(row.columns.enumerated()), id: \.element.content) { index, column in
        if column.content != .conversation, let frame = result.frame(of: column.content) {
          let tabbed = barred.contains(column.content)
          RowColumnView(
            content: column.content, shown: frame.shown, inTab: tabbed,
            close: column.pinned ? nil : { [model, window] in
              model.within(window) { model.closeRowColumn(at: index) }
            }
          )
          .frame(width: frame.rect.width, height: frame.rect.height)
          .background(ColumnsBackground.swiftUI)
          .background(marker(for: column.content, shown: frame.shown))
          .overlay(alignment: .top) {
            // In a leaf with a bar the tab is the header: a tab has its own ✕.
            if !tabbed {
              RowColumnMenu(index: index, model: model, window: window)
                .frame(height: ColumnHeaderLook.height)
            }
          }
          .padding(.leading, frame.rect.minX)
          .padding(.top, frame.rect.minY)
          .panelShown(frame.shown)
        }
      }
      ForEach(Array(result.dividers.enumerated()), id: \.offset) { _, line in
        treeDivider(line, kept: kept)
          .padding(.leading, line.rect.minX)
          .padding(.top, line.rect.minY)
          .zIndex(1)
      }
      ForEach(result.leaves, id: \.path) { leaf in
        if let bar = leaf.bar {
          RowTabBar(tabs: treeTabModels(leaf: leaf, row: row))
            .frame(width: bar.width, height: ColumnHeaderLook.height)
            .overlay(alignment: .bottom) { Divider() }
            .padding(.leading, bar.minX)
            .padding(.top, bar.minY)
            .zIndex(2)
        }
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
  }

  /// A divider of the tree: a drag resizes the two parts it lies between, by weight; a
  /// double-click makes the split's parts equal.
  private func treeDivider(_ line: ContentTreeLayout.Divider, kept: ContentTree) -> some View {
    let horizontal = line.axis == .column
    return PanelDividerGrab(
      width: SideColumnLayout.divider, fillsGap: true, horizontal: horizontal,
      onDrag: { distance in
        let start = treeDragStart ?? line.before
        if treeDragStart == nil { treeDragStart = start }
        let total = line.before + line.after
        let before = min(max(start + distance, line.beforeLeast), max(total - line.afterLeast, line.beforeLeast))
        dragTree = Self.resized(kept, at: line, before: before, total: total)
      },
      onEnd: { [model, window] in
        if let dragTree { model.within(window) { model.setSelectedTree(dragTree) } }
        dragTree = nil
        treeDragStart = nil
      },
      onDoubleClick: { [model, window] in
        model.within(window) { model.setSelectedTree(Self.evened(kept, at: line.path)) }
      }
    )
    .frame(
      width: horizontal ? line.rect.width : SideColumnLayout.divider,
      height: horizontal ? SideColumnLayout.divider : line.rect.height)
    .help("Drag to resize; double-click for equal sizes")
    .accessibilityLabel("Content divider \(line.path.map(String.init).joined(separator: "."))/\(line.index)")
  }

  /// `tree` with the part before `line` given `before` of the pair's `total` extent: the pair
  /// keeps its weight between them. A spill's joined parts scale together.
  static func resized(
    _ tree: ContentTree, at line: ContentTreeLayout.Divider, before: CGFloat, total: CGFloat
  ) -> ContentTree? {
    guard total > 0, case .split(let axis, var parts)? = tree[line.path], line.index > 0,
      line.index + line.afterSpan <= parts.count
    else { return nil }
    let after = line.index..<(line.index + line.afterSpan)
    let afterWeight = after.reduce(0.0) { $0 + parts[$1].weight }
    let pair = parts[line.index - 1].weight + afterWeight
    let first = pair * Double(before / total)
    let second = pair - first
    parts[line.index - 1].weight = first
    for index in after { parts[index].weight *= afterWeight > 0 ? second / afterWeight : 1 }
    return tree.replacing(at: line.path, with: .split(axis: axis, parts: parts))
  }

  /// `tree` with the parts of the split at `path` equal.
  static func evened(_ tree: ContentTree, at path: ContentTree.Path) -> ContentTree? {
    guard case .split(let axis, var parts)? = tree[path] else { return nil }
    for index in parts.indices { parts[index].weight = 1 }
    return tree.replacing(at: path, with: .split(axis: axis, parts: parts))
  }

  /// The tabs of a leaf's bar: its contents'. The conversation has the pane's own tabs. A
  /// click brings a tab to the front (a spill's, to the front of its host); a content not
  /// pinned has a ✕.
  private func treeTabModels(leaf: ContentTreeLayout.Leaf, row: ItemRow) -> PanelTabStrip.Tabs {
    let (model, window) = (model, window)
    let spill = $treeSpill
    let key = Array(leaf.path.dropLast())
    return {
      model.within(window) {
        let panels = model.selectedPanels
        var models: [PanelTabView.Model] = []
        for content in leaf.tabs {
          let inFront = content == leaf.front
          let select = {
            model.within(window) {
              if leaf.spilled {
                spill.wrappedValue[key] = content
              } else {
                model.showInTree(content)
              }
            }
          }
          if content == .conversation, let panels, panels.hasConversation || panels.viewer != nil {
            models += PanelTabStrip.ownModels(
              panels: panels, popOutConversation: panels.pane?.panelPopOut?(window?.panels) ?? nil,
              inFront: inFront, select: select)
            continue
          }
          var close: (() -> Void)?
          if let index = row.index(of: content), !row.columns[index].pinned {
            close = { model.within(window) { model.closeRowColumn(at: index) } }
          }
          models.append(
            RowColumnLook.tab(content, in: model, isSelected: inFront, close: close, select: select))
        }
        return models
      }
    }
  }

  /// A row column's `ActiveColumnMarker` (macs-8): a click in it makes it the window's
  /// active column; a click in no column (the conversation, the navigation) makes none.
  /// A column (a ⇧⌘-clicked link's, 045514: an item's or a viewer's) takes the focus once
  /// drawn, when the window's `columnToFocus` names what it shows.
  private func marker(for content: RowColumn.Content, shown: Bool) -> ActiveColumnMarker {
    // A bare row (a test's) is the active window's, as `within` takes it.
    let home = window ?? model.macroWindow
    return ActiveColumnMarker(
      shown: shown,
      activate: { [model, window] in model.within(window) { model.activateRowColumn(content) } },
      deactivate: { [home] in home.activeColumn = nil },
      focus: shown && home.columnToFocus == content,
      focused: { [home] in home.columnToFocus = nil })
  }

  /// A column's least width: the conversation's is its pane's (`FolderPaneView`).
  static func least(of content: RowColumn.Content) -> CGFloat {
    content == .conversation ? FolderPaneView.conversationLeast : SideColumnLayout.minimumWidth
  }

  /// The divider left of column `index`: a thin line in a gap that is all grab zone. A drag
  /// resizes the column with a kept width beside it (`ItemRowLayout.dragged`); a
  /// double-click makes every column share the row evenly.
  private func divider(
    at index: Int, widths: [CGFloat?], least: [CGFloat], frames: ItemRowLayout.Frames
  ) -> some View {
    PanelDividerGrab(
      width: SideColumnLayout.divider, fillsGap: true,
      onDrag: { distance in
        let (column, sign) = ItemRowLayout.dragged(divider: index, widths: widths)
        let start = dragStart ?? frames.columns[column].rect.width
        if dragStart == nil { dragStart = start }
        dragging = (column, max(start + sign * distance, least[column]))
      },
      onEnd: { [model, window] in
        if let dragging {
          model.within(window) { model.setRowColumnWidth(Double(dragging.width), at: dragging.column) }
        }
        dragging = nil
        dragStart = nil
      },
      onDoubleClick: { [model, window] in
        model.within(window) {
          for column in frames.columns.indices { model.setRowColumnWidth(nil, at: column) }
        }
      }
    )
    .help("Drag to resize the column; double-click for equal widths")
    .accessibilityLabel("Content column divider \(index)")
  }

  /// The tabs of the bar: in Tabs every column's, else the spilled ones'. The conversation's
  /// column has the pane's own tabs (its conversation, a file session's files). Another
  /// item's column is the row's own (153923). A click brings a tab to the front; a column
  /// not pinned has a ✕.
  private func tabModels(row: ItemRow, among indices: [Int], front: Int?, tabs: Bool)
    -> PanelTabStrip.Tabs
  {
    let (model, window) = (model, window)
    let spill = $spillFront
    return {
      model.within(window) {
        let panels = model.selectedPanels
        var models: [PanelTabView.Model] = []
        for index in indices {
          let column = row.columns[index]
          let inFront = index == front
          let select = {
            RowColumnLook.selectTab(
              index, tabs: tabs, in: model, window: window, spill: { spill.wrappedValue = $0 })
          }
          if column.content == .conversation, let panels, panels.hasConversation || panels.viewer != nil {
            models += PanelTabStrip.ownModels(
              panels: panels, popOutConversation: panels.pane?.panelPopOut?(window?.panels) ?? nil,
              inFront: inFront, select: select)
            continue
          }
          let close = column.pinned ? nil : { model.within(window) { model.closeRowColumn(at: index) } }
          models.append(
            RowColumnLook.tab(column.content, in: model, isSelected: inFront, close: close, select: select))
        }
        return models
      }
    }
  }
}

/// How a column of the row is named and drawn as a tab.
@MainActor
enum RowColumnLook {
  /// A row tab clicked: in Tabs its column comes to the front; in Columns the spilled tab
  /// takes its host's place (`spill`).
  static func selectTab(
    _ index: Int, tabs: Bool, in model: AppModel, window: MacroWindow?, spill: (Int) -> Void
  ) {
    model.within(window) {
      if tabs { model.selectRowFront(index) } else { spill(index) }
    }
  }

  /// What a shell's column says while its agent hasn't opened it.
  static func waitingWords(shell name: String) -> String {
    "Waiting for its agent to open shell \(name)."
  }

  /// A column's title: the agent's name for its conversation, its shell's agent and name, a
  /// file's name, another item's name.
  static func title(of content: RowColumn.Content, in model: AppModel) -> String {
    switch content {
    case .conversation: model.selectedPanels?.title ?? ""
    case .toolCalls: ToolCallsLook.rowTitle
    case .shell(_, _, let name):
      if let place = model.rowShell(content),
        let agent = model.macroWindow.panels.agentName?(place.owner)
      {
        "\(agent) · \(ShellLabelView.shown(name, label: nil))"
      } else {
        ShellLabelView.shown(name, label: nil)
      }
    case .viewer(_, let path): model.rowViewer(content)?.name ?? (path as NSString).lastPathComponent
    case .item(let placed): RowColumnLook.title(of: model.columnContent(placed))
    }
  }

  /// A column's tab.
  static func tab(
    _ content: RowColumn.Content, in model: AppModel, isSelected: Bool,
    close: (() -> Void)?, select: @escaping () -> Void
  ) -> PanelTabView.Model {
    let title = title(of: content, in: model)
    switch content {
    case .conversation:
      return PanelTabView.Model(
        title: title, symbol: nil, isSelected: isSelected, help: title, accessibility: title,
        progress: model.selectedPanels?.progress, popOut: nil, close: close, select: select)
    case .toolCalls:
      return PanelTabStrip.toolCallsModel(
        isSelected: isSelected, hide: close ?? {}, select: select)
    case .shell:
      return PanelTabStrip.slotModel(
        title: title, shell: model.rowShell(content), isSelected: isSelected, popOut: nil,
        close: close ?? {}, select: select)
    case .viewer:
      let symbol = model.rowViewer(content).map(PanelTabStrip.fileSymbol(of:)) ?? "doc"
      return PanelTabView.Model(
        title: title, symbol: symbol, isSelected: isSelected,
        help: "\(title), in a content column", accessibility: title, progress: nil,
        popOut: nil, close: close, select: select)
    case .item(let placed):
      return PanelTabView.Model(
        title: title, symbol: RowColumnLook.symbol(of: model.columnContent(placed)),
        isSelected: isSelected, help: "\(title), in a content column", accessibility: title,
        progress: nil, popOut: nil, close: close, select: select)
    }
  }
}

/// The row's tab bar: the Tabs bar itself (`PanelTabStrip`), with the row's columns' tabs.
struct RowTabBar: NSViewRepresentable {
  let tabs: PanelTabStrip.Tabs

  static let accessibilityLabel = "Content columns, as tabs"

  func makeNSView(context: Context) -> PanelTabStrip {
    let strip = PanelTabStrip(tabs: tabs)
    strip.setAccessibilityLabel(Self.accessibilityLabel)
    return strip
  }

  func updateNSView(_ strip: PanelTabStrip, context: Context) {
    strip.update(tabs: tabs)
  }

  static func dismantleNSView(_ strip: PanelTabStrip, coordinator: ()) {
    strip.tearDown()
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelTabStrip, context: Context)
    -> CGSize?
  {
    PanelTabBar.size(for: proposal)
  }
}

/// One column of the row other than the conversation: the agent's Tool Calls, a shell under
/// its header, or a viewer's pane. One not open yet says so under its title.
struct RowColumnView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let content: RowColumn.Content
  /// Drawn: a column, or its tab in front.
  var shown = true
  /// A tab's column: its tab is its header's name.
  var inTab = false
  /// Closes the column; nil for a pinned one.
  var close: (() -> Void)?

  var body: some View {
    // Its own window's row: another window's body is drawn while this one is current.
    model.within(window) { columnBody }
      .environment(\.paneShown, shown)
      .environment(\.columnInTab, inTab)
  }

  @ViewBuilder private var columnBody: some View {
    switch content {
    case .conversation:
      EmptyView()
    case .toolCalls:
      ToolCallsSlotView(
        pane: model.selectedPanels?.pane, agent: model.selectedPanels?.title ?? "",
        who: model.toolCallsWho(of: model.selectedPanels?.pane), hide: close ?? {}, isShown: shown)
    case .shell(_, _, let name):
      if let place = model.liveContent(of: content)?.shell {
        RowShellView(place: place, window: model.macroWindow.panels, close: close)
          .id(place)
      } else {
        // Its agent is stopped, or hasn't opened the shell yet (macs-33).
        waiting(symbol: SidebarSymbols.shell, words: RowColumnLook.waitingWords(shell: name))
      }
    case .viewer:
      if let viewer = model.rowViewer(content) {
        ViewerPaneView(viewer: viewer, isSelected: shown, onClose: close)
          // Another file is another pane: its zoom and controls start afresh.
          .id(viewer.id)
      } else if model.isViewerInAnotherWindow(content) {
        // The file's one viewer is in another window (153923 4b): this one names it only.
        waiting(symbol: "doc", words: nil)
      } else {
        waiting(symbol: "doc", words: "Opening…")
      }
    case .item(let placed):
      itemColumn(placed)
    }
  }

  /// Another item in the row (an agent, a file): under a header of the row's own where its
  /// content draws none, as the strip's columns were.
  ///
  /// - **The chrome** (044915): the column's close and title drag, for the header of what it
  ///   shows. It is built from the item's strip column (the strip holds the row's `.item`
  ///   columns, 153923). None in a tab, whose tab is its header, nor on a pinned column,
  ///   which has no close.
  /// - **The row's own header** takes the same title drag.
  private func itemColumn(_ placed: Placed) -> some View {
    let item = model.columnContent(placed, in: window?.id)
    let showing = model.columnShowing(placed)
    let chrome = inTab || close == nil ? nil : showing.map { ColumnChrome(showing: $0, model: model, window: window) }
    return VStack(spacing: 0) {
      if !inTab,
        RowColumnLook.ownsHeader(
          item, panels: ColumnContentBody.panels(of: item, model: model, window: window))
      {
        ColumnHeader(
          symbol: RowColumnLook.symbol(of: item),
          close: close.map { ColumnHeaderClose(title: ColumnStripLook.closeTitle, action: $0) },
          popOut: nil
        ) {
          ColumnHeaderTitle(title: RowColumnLook.title(of: item))
            // macs-27: the title drags the column.
            .overlay {
              if let showing {
                ColumnDragHandle(
                  showing: showing, title: RowColumnLook.title(of: item), model: model, window: window)
              }
            }
        } actions: {
          EmptyView()
        }
        Divider()
      }
      ColumnContentBody(
        content: item, shown: shown, chrome: chrome,
        startFresh: Self.startFresh(showing, model: model, window: window)
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// A fresh agent's Start, for the item column showing `showing` (macs-33): starts the agent
  /// in its column, in the column's window, as the strip's columns did. Nil (a disabled
  /// Start) when no column shows it.
  static func startFresh(_ showing: Showing?, model: AppModel, window: MacroWindow?)
    -> (() -> Void)?
  {
    guard let showing else { return nil }
    return { model.within(window) { model.startFreshAgent(in: showing) } }
  }

  /// A column whose shell or viewer isn't open yet, or is open in another window: its
  /// header, and what it waits for (nil: the header's name alone).
  private func waiting(symbol: String, words: String?) -> some View {
    VStack(spacing: 0) {
      ColumnHeader(
        symbol: symbol,
        close: close.map { ColumnHeaderClose(title: SlotHeader.closeTitle, action: $0) },
        popOut: nil
      ) {
        ColumnHeaderTitle(title: RowColumnLook.title(of: content, in: model))
      } actions: {
        EmptyView()
      }
      Divider()
      if let words {
        Text(words)
          .font(.callout)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .padding()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
}

/// The right-click menu of a row column's header (153923), as the strip's header had
/// (`ColumnDragHandleView.closingMenu`): Close Column, then Close Other Columns, greyed when
/// no other column of the row can close. Laid over the header band, it takes right-clicks
/// and control-clicks only: every other click reaches the header below it.
struct RowColumnMenu: NSViewRepresentable {
  let index: Int
  let model: AppModel
  let window: MacroWindow?

  func makeNSView(context: Context) -> RowColumnMenuView {
    let view = RowColumnMenuView()
    update(view)
    return view
  }

  func updateNSView(_ view: RowColumnMenuView, context: Context) {
    update(view)
  }

  private func update(_ view: RowColumnMenuView) {
    view.index = index
    view.model = model
    view.macroWindow = window
  }
}

/// The menu's view: hit only by a menu click, so the header's title and buttons keep theirs.
final class RowColumnMenuView: NSView {
  /// The column's index in the selected item's row.
  var index = 0
  weak var model: AppModel?
  weak var macroWindow: MacroWindow?

  /// A right-click, or a control-click.
  static func isMenuClick(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags) -> Bool {
    type == .rightMouseDown || (type == .leftMouseDown && modifiers.contains(.control))
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let event = NSApp.currentEvent, Self.isMenuClick(event.type, event.modifierFlags) else { return nil }
    return super.hitTest(point)
  }

  override func menu(for event: NSEvent) -> NSMenu? { closingMenu() }

  override func mouseDown(with event: NSEvent) {
    guard event.modifierFlags.contains(.control), let menu = closingMenu() else { return }
    NSMenu.popUpContextMenu(menu, with: event, for: self)
  }

  /// Close Column (greyed for the conversation and a pinned column), then Close Other
  /// Columns (`AppModel.canCloseOtherColumns`); nil before the view has its model.
  func closingMenu() -> NSMenu? {
    guard let model else { return nil }
    let menu = NSMenu()
    menu.autoenablesItems = false
    let close = NSMenuItem(title: AppModel.closeColumnTitle, action: #selector(closeColumn), keyEquivalent: "")
    close.target = self
    close.isEnabled = closable(in: model)
    menu.addItem(close)
    let others = NSMenuItem(
      title: AppModel.closeOtherColumnsTitle, action: #selector(closeOtherColumns), keyEquivalent: "")
    others.target = self
    others.isEnabled = model.canCloseOtherColumns(than: .row(index), in: macroWindow ?? model.macroWindow)
    menu.addItem(others)
    menu.addItem(.separator())
    for (title, axis) in [("Split Right", ContentTree.Axis.row), ("Split Down", .column)] {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let choices = NSMenu()
      choices.autoenablesItems = false
      for choice in splitChoices(in: model) {
        let entry = NSMenuItem(
          title: RowColumnLook.title(of: choice, in: model), action: #selector(splitWith(_:)),
          keyEquivalent: "")
        entry.target = self
        entry.representedObject = SplitRequest(axis: axis, content: choice)
        choices.addItem(entry)
      }
      item.submenu = choices
      item.isEnabled = !choices.items.isEmpty
      menu.addItem(item)
    }
    let leaf = NSMenuItem(title: "Close Leaf", action: #selector(closeLeaf), keyEquivalent: "")
    leaf.target = self
    leaf.isEnabled = model.within(macroWindow ?? model.macroWindow) {
      model.selectedRow.map { $0.columns.indices.contains(index) && model.canCloseLeaf(holding: $0.columns[index].content) }
        ?? false
    }
    menu.addItem(leaf)
    return menu
  }

  /// What a Split offers, other than the column the menu is on.
  private func splitChoices(in model: AppModel) -> [RowColumn.Content] {
    model.within(macroWindow ?? model.macroWindow) {
      guard let row = model.selectedRow, row.columns.indices.contains(index) else { return [] }
      let anchor = row.columns[index].content
      return model.splitChoices.filter { $0 != anchor || (model.selectedTree?.path(of: anchor)
        .flatMap { model.selectedTree?[$0] }.map { if case .leaf(let tabs, _) = $0 { tabs.count > 1 } else { true } } ?? true) }
    }
  }

  final class SplitRequest: NSObject {
    let axis: ContentTree.Axis
    let content: RowColumn.Content
    init(axis: ContentTree.Axis, content: RowColumn.Content) {
      (self.axis, self.content) = (axis, content)
    }
  }

  @objc func splitWith(_ sender: NSMenuItem) {
    guard let model, let request = sender.representedObject as? SplitRequest else { return }
    model.within(macroWindow ?? model.macroWindow) {
      guard let row = model.selectedRow, row.columns.indices.contains(index) else { return }
      model.splitLeaf(holding: row.columns[index].content, along: request.axis, showing: request.content)
    }
  }

  @objc func closeLeaf() {
    guard let model else { return }
    model.within(macroWindow ?? model.macroWindow) {
      guard let row = model.selectedRow, row.columns.indices.contains(index) else { return }
      model.closeLeaf(holding: row.columns[index].content)
    }
  }

  /// Read in this view's window: another window's selected item has another row.
  private func closable(in model: AppModel) -> Bool {
    model.within(macroWindow ?? model.macroWindow) {
      guard let row = model.selectedRow, row.columns.indices.contains(index) else { return false }
      return row.columns[index].content != .conversation && !row.columns[index].pinned
    }
  }

  @objc func closeColumn() {
    guard let model, closable(in: model) else { return }
    model.within(macroWindow ?? model.macroWindow) { model.closeRowColumn(at: index) }
  }

  @objc func closeOtherColumns() {
    guard let model else { return }
    model.closeOtherColumns(than: .row(index), in: macroWindow ?? model.macroWindow)
  }
}

/// A shell in a column of the row: its header (with the column's ✕), its terminal, and its
/// composer. A shell that has closed says so.
struct RowShellView: View {
  let place: ShellPlace
  let window: WindowPanels
  var close: (() -> Void)?

  var body: some View {
    let agent = window.agentName?(place.owner) ?? ""
    let pane = window.agentPane?(place.owner)
    let shells = pane?.shells ?? window.shells?(place.owner)
    let shell = shells?.shell(place.name)
    VStack(spacing: 0) {
      ShellHeader(
        agent: agent, name: place.name, shell: shell, stop: { shells?.stop(place.name) },
        closeSlot: close, popOut: nil)
      Divider()
      if let shells, let shell {
        ShellTerminalHost(terminal: shells.terminal(shell.name), window: window.id)
        if let pane {
          Divider()
          ShellComposer(pane: pane, name: shell.name)
        }
      } else {
        Text("This shell has closed.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
}

/// What a column of another item draws below its header: an agent's pane, a file's view,
/// or what it waits for. The strip's columns drew it, and the row's item columns do (153923):
/// the strip folds into the row.
struct ColumnContentBody: View {
  let content: ColumnContent
  /// Drawn: a column, or its tab in front.
  var shown = true
  /// The column's close and title drag for the content's header (044915); nil in a tab.
  var chrome: ColumnChrome?
  /// A fresh agent's Start (macs-33); nil: none yet.
  var startFresh: (() -> Void)?
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  /// The panels of the agent `content` shows, as its view reads them: a folder agent's in
  /// the column's window; an attached agent's as `FileSessionPaneView` builds them there.
  @MainActor static func panels(of content: ColumnContent, model: AppModel, window: MacroWindow?)
    -> AgentPanels?
  {
    switch content {
    case .agent(_, let pane?):
      (pane as? ProtocolPane).map {
        AgentPanels.folder($0, window: (window ?? model.macroWindow).panels)
      }
    case .fileAgent(_, let pane, let view):
      AgentPanels.file(model.primaryViewer(of: view), files: [view], pane: pane)
    case .agent(_, nil), .file, .opening, .freshAgent, .gone:
      nil
    }
  }

  var body: some View {
    switch content {
    case .agent(_, let pane?):
      // A bare column (a test's) is the active window's, as `WindowColumn` says: never
      // nil, which would take the view another window's deck holds.
      ColumnPaneHost(
        pane: pane, shown: shown, windowID: (window ?? model.macroWindow).id, chrome: chrome)
    case .agent(let session, .none):
      ContentUnavailableView {
        Label(SessionRowPresentation(session).title, systemImage: "circle")
      } description: {
        Text("Not running.")
      } actions: {
        Button("Start") { [model, window] in
          model.within(window) { _ = model.startConversation(session.id, selecting: false) }
        }
        .disabled(session.activeElsewhere)
      }
    // An attached agent's column: its transcript beside its file's view (macs-30), as the
    // side panel lays out a file with its agent; that view is one of the file's.
    case .fileAgent(let session, let pane, let view):
      FileSessionPaneView(
        viewer: model.primaryViewer(of: view), files: [view], isSelected: shown,
        agent: (session, pane)
      )
      .environment(\.paneShown, shown)
      .environment(\.inAgentColumn, !content.offersEdit)
      .environment(\.columnChrome, chrome)
    // A file's column is one view of its session, alone (macs-28): the file's agent pane
    // has one host, so its transcript stays with the file's row in the side panel.
    case .file(let viewer):
      Group {
        if let editor = viewer.editor {
          EditorPaneView(viewer: viewer, editor: editor, isSelected: shown)
        } else {
          ViewerPaneView(viewer: viewer, isSelected: shown)
        }
      }
      .environment(\.paneShown, shown)
      .environment(\.inAgentColumn, !content.offersEdit)
      .environment(\.columnChrome, chrome)
    case .opening(let path):
      ContentUnavailableView {
        Label(
          (path as NSString).lastPathComponent,
          systemImage: RowColumnLook.symbol(of: .opening(path)))
      } description: {
        Text("Opens once its harness is ready.")
      }
    // A new agent saved before it had a stamp (macs-33): launch starts none; Start does.
    case .freshAgent(let microspace, let folder):
      ContentUnavailableView {
        Label("New Agent", systemImage: RowColumnLook.symbol(of: content))
      } description: {
        Text(
          "New agent in folder \(RowColumnLook.freshAgentFolder(folder, in: model.store.microspace(microspace))). Not started."
        )
      } actions: {
        Button("Start") { startFresh?() }
          .disabled(startFresh == nil)
      }
    case .gone:
      ContentUnavailableView(
        "Gone", systemImage: RowColumnLook.symbol(of: .gone),
        description: Text("What this column showed has closed. Its ✕ clears it."))
    }
  }
}
