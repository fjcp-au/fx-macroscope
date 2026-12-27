import MacroHarness
import MacsModel
import MacsSharedSwiftUI
import SwiftUI

/// What every column header shares (design 5, "Columns 2+ and their headers"): one
/// height, so the columns' tops line up, and the agent's progress bar's width.
enum ColumnHeaderLook {
  /// The one height of a column's top: every `ColumnHeader` and the Tabs bar.
  static let height: CGFloat = 28
  /// The header's progress bar is wider than the row's.
  static let progressWidth: CGFloat = 80
  /// Below this header width the progress shows its bar alone (064013); its tooltip keeps
  /// the count and label.
  static let progressWordsMinimum: CGFloat = 360
  /// The progress's words never ask for less than this, so they show above the threshold.
  static let progressWordsLeast: CGFloat = 24
  /// The least a name is cut short to beside the progress, in both headers.
  static let titleLeast: CGFloat = 24

  static func showsProgressWords(width: CGFloat) -> Bool { width >= progressWordsMinimum }
  /// The close button, shown while the pointer is over the header.
  static let closeSymbol = "xmark"
  /// The close's side, and its x from the header's leading edge (044633): a tab's, so a
  /// header's ✕ lines up with the tab's when its column becomes a tab.
  static let closeSize = TabBarLook.buttonSize
  static let closeX = TabBarLook.sideInset + TabBarLook.buttonInset
  /// How far the close sits inside the headers' leading inset (the AppKit headers' slot).
  static let closeLead = closeX - ColumnHeaderSlots.inset
  /// The room between the close and the icon.
  static let closeGap: CGFloat = 6
  /// The pop-out button (D5), shown while the pointer is over the header: Open Panel in
  /// New Window (102328), the whole content panel, never the one column.
  static let popOutSymbol = "arrow.up.forward.app"
  static let popOutTitle = AppModel.openPanelInNewWindowTitle
}

extension EnvironmentValues {
  /// Drawn as a tab's column (D5: a spilled column, or a slot in Tabs): the tab is its
  /// header's name, close and pop-out, so the header keeps only its actions.
  @Entry var columnInTab = false
  /// Drawn in an attached agent's column of the row: its file's viewer offers no Edit,
  /// which would flip the side panel, not the column (the lead's 115330).
  @Entry var inAgentColumn = false
  /// A row column's chrome (044915): set by the row's column of another item
  /// (`RowColumnView`), read by the header of what it shows. Nil elsewhere.
  @Entry var columnChrome: ColumnChrome? = nil
}

/// What a row's column of another item hands the header of what it shows (044915), so the
/// column has one header, the content's: the column's close, and the title's drag
/// (macs-27) and right-click Close (macs-8), which need the column's `Showing`, the strip's
/// (153923: the strip holds the row's `.item` columns).
struct ColumnChrome {
  let showing: Showing
  let model: AppModel
  let window: MacroWindow?

  /// The header's close: closes the column.
  @MainActor func close() {
    model.within(window) { model.closeColumn(showing) }
  }

  /// The close as a SwiftUI header's button.
  @MainActor var headerClose: ColumnHeaderClose {
    ColumnHeaderClose(title: ColumnStripLook.closeTitle) { [self] in close() }
  }
}

/// A column's close or pop-out: what it does and what it says.
struct ColumnHeaderClose {
  let title: String
  let action: () -> Void
}

/// One header for every column of the detail (design 5): at the left, while the pointer is
/// over the header, its close (044633, as a tab's), then the item's icon in the accent
/// colour, its name (the caller's `title`, bold and middle-truncated), the caller's
/// `middle` centred on the header (`ColumnHeaderSlots`, 064013), then at the right its
/// actions and, on hover, its pop-out (Open Panel in New Window, 102328: the whole panel,
/// whichever column's). Column 2 (the item's conversation) has no close. 28 pt high, with
/// a `Divider` under it at the caller: the
/// transcript and the terminal are AppKit views, so `.safeAreaBar`'s scroll edge effect has
/// nothing of SwiftUI's to act on.
struct ColumnHeader<Title: View, Middle: View, Actions: View>: View {
  var symbol: String?
  var close: ColumnHeaderClose?
  var popOut: ColumnHeaderClose?
  @ViewBuilder var title: () -> Title
  @ViewBuilder var middle: () -> Middle
  @ViewBuilder var actions: () -> Actions

  @State private var hovering = false
  @Environment(\.columnInTab) private var inTab

  init(
    symbol: String? = nil, close: ColumnHeaderClose? = nil, popOut: ColumnHeaderClose? = nil,
    @ViewBuilder title: @escaping () -> Title, @ViewBuilder middle: @escaping () -> Middle,
    @ViewBuilder actions: @escaping () -> Actions
  ) {
    self.symbol = symbol
    self.close = close
    self.popOut = popOut
    self.title = title
    self.middle = middle
    self.actions = actions
  }

  var body: some View {
    ColumnHeaderSlots {
      if !inTab, let close {
        hoverButton(close, symbol: ColumnHeaderLook.closeSymbol)
          .frame(width: ColumnHeaderLook.closeSize, height: ColumnHeaderLook.closeSize)
          .layoutValue(key: ColumnHeaderSlots.Key.self, value: .close)
      }
      HStack(spacing: 6) {
        if !inTab {
          if let symbol {
            Image(systemName: symbol)
              .imageScale(.small)
              .foregroundStyle(.tint)
              .accessibilityHidden(true)
          }
          title()
        }
      }
      .layoutValue(key: ColumnHeaderSlots.Key.self, value: .left)
      middle()
        .layoutValue(key: ColumnHeaderSlots.Key.self, value: .middle)
      HStack(spacing: 6) {
        actions()
        if !inTab, let popOut {
          hoverButton(popOut, symbol: ColumnHeaderLook.popOutSymbol)
        }
      }
      .layoutValue(key: ColumnHeaderSlots.Key.self, value: .right)
    }
    .frame(height: ColumnHeaderLook.height)
    .font(.callout)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isHeader)
  }

  private func hoverButton(_ action: ColumnHeaderClose, symbol: String) -> some View {
    Button(action: action.action) {
      Image(systemName: symbol).font(.caption2.weight(.semibold))
    }
    .buttonStyle(.borderless)
    .help(action.title)
    .accessibilityLabel(action.title)
    // Hidden, not gone, so the header's contents don't move and VoiceOver finds it.
    .opacity(hovering ? 1 : 0)
  }
}

extension ColumnHeader where Middle == EmptyView {
  /// A header with nothing in the middle.
  init(
    symbol: String? = nil, close: ColumnHeaderClose? = nil, popOut: ColumnHeaderClose? = nil,
    @ViewBuilder title: @escaping () -> Title, @ViewBuilder actions: @escaping () -> Actions
  ) {
    self.init(
      symbol: symbol, close: close, popOut: popOut, title: title, middle: { EmptyView() },
      actions: actions)
  }
}

/// A column header's slots (064013), each child tagged with its `Key`: the close, when
/// there is one, at a tab's ✕ place (`ColumnHeaderLook.closeX`, 044633); the left (the
/// icon and name) at the leading inset, or after the close; the right (the actions and hover buttons) at the
/// trailing inset, and the middle (an agent's progress) centred on the header. The middle
/// keeps `gap` clear of the left's least width (its icon and `titleLeast` of name) and of
/// the right; the left is cut short to what the middle leaves it. Below
/// `ColumnHeaderLook.progressWordsMinimum` the middle is proposed at most the bar's width,
/// so `ColumnHeaderProgress` shows the bar alone. A middle with no width, or wider than the
/// room between, counts as none and is proposed nothing.
struct ColumnHeaderSlots: Layout {
  enum Slot { case close, left, middle, right }

  struct Key: LayoutValueKey {
    static let defaultValue = Slot.left
  }

  /// The header's padding at each side.
  static let inset: CGFloat = 8
  /// The least room between the middle and its neighbours.
  static let gap: CGFloat = 8

  /// Where the slots go, as x offsets from the header's leading edge.
  struct Placement: Equatable {
    var leftWidth: CGFloat
    var middleX: CGFloat?
    var rightX: CGFloat
    /// Where the left starts: the inset, or past the close.
    var leftX: CGFloat = ColumnHeaderSlots.inset
    /// Where the close goes; nil with none.
    var closeX: CGFloat?
  }

  /// Where the left starts, after a close `close` wide (0: none).
  static func leading(close: CGFloat) -> CGFloat {
    close > 0 ? ColumnHeaderLook.closeX + close + ColumnHeaderLook.closeGap : inset
  }

  /// The slots in a header `width` wide, from the left's least and ideal widths, the
  /// middle's (nil or 0: none), the right's and the close's (0: none).
  static func place(
    width: CGFloat, leftMin: CGFloat, leftIdeal: CGFloat, middle: CGFloat?, right: CGFloat,
    close: CGFloat = 0
  ) -> Placement {
    let leftX = leading(close: close)
    let closeX: CGFloat? = close > 0 ? ColumnHeaderLook.closeX : nil
    let rightX = width - inset - right
    let rightStart = rightX - (right > 0 ? gap : 0)
    let leftEnd = leftX + leftMin + (leftMin > 0 ? gap : 0)
    guard let middle, middle > 0, middle <= rightStart - leftEnd else {
      return Placement(
        leftWidth: max(0, min(leftIdeal, rightStart - leftX)), middleX: nil, rightX: rightX,
        leftX: leftX, closeX: closeX)
    }
    let x = min(max((width - middle) / 2, leftEnd), rightStart - middle)
    return Placement(
      leftWidth: max(0, min(leftIdeal, x - gap - leftX)), middleX: x, rightX: rightX,
      leftX: leftX, closeX: closeX)
  }

  /// The width the middle is proposed: all the room between the left's least width and
  /// the right, or below the threshold no more than the bar's width.
  static func middleProposal(
    width: CGFloat, leftMin: CGFloat, right: CGFloat, close: CGFloat = 0
  ) -> CGFloat {
    let leftEnd = leading(close: close) + leftMin + (leftMin > 0 ? gap : 0)
    let rightStart = width - inset - right - (right > 0 ? gap : 0)
    let room = max(0, rightStart - leftEnd)
    guard ColumnHeaderLook.showsProgressWords(width: width) else {
      return min(room, ColumnHeaderLook.progressWidth)
    }
    return room
  }

  /// The left's least width: as narrow as it goes, plus `titleLeast` of name, never more
  /// than its ideal.
  static func leftLeast(atZero: CGFloat, ideal: CGFloat) -> CGFloat {
    min(ideal, atZero + ColumnHeaderLook.titleLeast)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let height = proposal.height ?? ColumnHeaderLook.height
    if let width = proposal.width { return CGSize(width: width, height: height) }
    let close = subviews.first { $0[Key.self] == .close }?.sizeThatFits(.unspecified).width ?? 0
    let widths = subviews.filter { $0[Key.self] != .close }
      .map { $0.sizeThatFits(.unspecified).width }.filter { $0 > 0 }
    let gaps = CGFloat(max(0, widths.count - 1)) * Self.gap
    return CGSize(
      width: Self.leading(close: close) + Self.inset + widths.reduce(0, +) + gaps, height: height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let close = subviews.first { $0[Key.self] == .close }
    let closeWidth = close?.sizeThatFits(.unspecified).width ?? 0
    let left = subviews.first { $0[Key.self] == .left }
    let middle = subviews.first { $0[Key.self] == .middle }
    let right = subviews.first { $0[Key.self] == .right }
    let rightWidth = right?.sizeThatFits(.unspecified).width ?? 0
    let leftIdeal = left?.sizeThatFits(.unspecified).width ?? 0
    let leftMin = Self.leftLeast(
      atZero: left?.sizeThatFits(ProposedViewSize(width: 0, height: bounds.height)).width ?? 0,
      ideal: leftIdeal)
    let middleProposal = ProposedViewSize(
      width: Self.middleProposal(
        width: bounds.width, leftMin: leftMin, right: rightWidth, close: closeWidth),
      height: bounds.height)
    let placement = Self.place(
      width: bounds.width, leftMin: leftMin, leftIdeal: leftIdeal,
      middle: middle?.sizeThatFits(middleProposal).width, right: rightWidth, close: closeWidth)
    if let x = placement.closeX {
      close?.place(
        at: CGPoint(x: bounds.minX + x, y: bounds.midY), anchor: .leading,
        proposal: ProposedViewSize(width: closeWidth, height: ColumnHeaderLook.closeSize))
    }
    left?.place(
      at: CGPoint(x: bounds.minX + placement.leftX, y: bounds.midY), anchor: .leading,
      proposal: ProposedViewSize(width: placement.leftWidth, height: bounds.height))
    if let x = placement.middleX {
      middle?.place(
        at: CGPoint(x: bounds.minX + x, y: bounds.midY), anchor: .leading,
        proposal: middleProposal)
    } else {
      middle?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .zero)
    }
    right?.place(
      at: CGPoint(x: bounds.minX + placement.rightX, y: bounds.midY), anchor: .leading,
      proposal: ProposedViewSize(width: rightWidth, height: bounds.height))
  }
}

/// An item's name in its column's header: bold, on one line, its middle cut short.
struct ColumnHeaderTitle: View {
  let title: String
  var help: String?

  var body: some View {
    Text(title)
      .bold()
      .lineLimit(1)
      .truncationMode(.middle)
      .help(help ?? title)
  }
}

/// An agent's own progress (`set-progress`) in its header: the still bar and its words,
/// re-read each minute so a bar the agent stopped updating dims on its own. Proposed no
/// more than the bar's width (`ColumnHeaderSlots` below the threshold), it shows the bar
/// alone; the tooltip keeps the words. Proposed less, it shows nothing.
struct ColumnHeaderProgress: View {
  let progress: HarnessAgentProgress

  var body: some View {
    TimelineView(.everyMinute) { context in
      let bar = AgentProgressBar(
        fraction: progress.fraction, text: progress.spokenWithStaleness(now: context.date),
        stale: progress.isStale(now: context.date), width: ColumnHeaderLook.progressWidth)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) {
          bar
          Text(progress.text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityHidden(progress.fraction != nil)
            // Asks for little, so the words show, cut short, whenever there is room.
            .frame(idealWidth: ColumnHeaderLook.progressWordsLeast, alignment: .leading)
        }
        bar
        Color.clear.frame(width: 0, height: 0)
      }
      .help(progress.help(now: context.date))
    }
  }
}

/// Column 2's header for an agent: its icon and name, its progress centred; no close
/// (design 5: the conversation is always the item's first column), except as a strip
/// column's only header (044915), which closes the column; its Tool Calls button
/// (design 133730), always shown; its pop-out moves the whole item to a new window.
struct ConversationColumnHeader: View {
  let title: String
  var symbol: String? = SidebarSymbols.agent
  var progress: HarnessAgentProgress?
  var popOut: (() -> Void)?
  /// The agent's home, when it isn't the default (`SessionRowPresentation.homeLine`,
  /// macs-7): small and grey after the name.
  var home: String?
  /// Whether the agent's Tool Calls tab shows; nil for no Tool Calls button.
  var toolCallsShown: Bool? = nil
  /// The Tool Calls button's press (`AgentPanels.toggleToolCalls`).
  var toggleToolCalls: () -> Void = {}
  /// The strip column's close and title drag (044915), when this is a strip column's only
  /// header; nil elsewhere, where there is no close.
  var chrome: ColumnChrome? = nil

  var body: some View {
    ColumnHeader(
      symbol: symbol,
      close: chrome?.headerClose,
      popOut: popOut.map { ColumnHeaderClose(title: ColumnHeaderLook.popOutTitle, action: $0) }
    ) {
      HStack(spacing: 8) {
        ColumnHeaderTitle(title: title)
          .overlay {
            if let chrome {
              ColumnDragHandle(
                showing: chrome.showing, title: title, model: chrome.model, window: chrome.window)
            }
          }
        if let home {
          Text(home)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(home)
        }
      }
    } middle: {
      if let progress { ColumnHeaderProgress(progress: progress) }
    } actions: {
      if let shown = toolCallsShown {
        let name = ToolCallsLook.buttonTitle(shown: shown)
        Button(action: toggleToolCalls) {
          Image(systemName: ToolCallsLook.buttonSymbol(shown: shown))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(name)
        .accessibilityLabel(name)
      }
    }
  }
}
