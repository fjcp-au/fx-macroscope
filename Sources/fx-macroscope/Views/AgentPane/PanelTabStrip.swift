import AppKit
import MacroHarness
import Observation

/// The Tabs bar in AppKit (AppKit 3, item 113357), with Finder's tabs' look (the Finder
/// tabs design, item 135243): the tabs share the bar's track equally (`TabBarGeometry`),
/// each with its icon, name and progress as one group centred in it, no "+". In order: the
/// conversation, the file's tabs, then the slots. A slot's tab shows a small ✕ at its left
/// edge while the pointer is over it, and a tab that can pop out shows its pop-out at its
/// right edge the same way; the group keeps their room either way, so nothing shifts as
/// the pointer crosses. The strip draws the track under the tabs (`TabBarPainter`): the
/// front tab a raised lozenge, a tab behind under the pointer a faint fill, hairlines
/// between the tabs behind. To accessibility, as Finder's, the strip is a tab group and each
/// tab a radio button, selected in front.
///
/// SwiftUI's `PanelTabBar`, `RowTabBar` and `FileTabBar` wrap it; the folder pane (`FolderPaneView`)
/// holds it directly. It reads its tabs under Observation and rebuilds them when they change.
@MainActor
final class PanelTabStrip: NSView {
  /// The panels to show and the conversation's pop-out, read afresh on each change.
  typealias Source = @MainActor () -> (panels: AgentPanels, popOut: (() -> Void)?)
  /// The tabs to show, read afresh on each change.
  typealias Tabs = @MainActor () -> [PanelTabView.Model]
  private var source: Tabs
  private var tabs: [PanelTabView] = []
  private var isTornDown = false
  private var minute: Timer?
  private var hasProgress = false
  /// The track the strip last asked to draw.
  private var drawnTrack = CGRect.null

  convenience init(panels: AgentPanels, popOutConversation: (() -> Void)?) {
    self.init(source: { (panels, popOutConversation) })
  }

  convenience init(source: @escaping Source) {
    self.init(tabs: {
      let (panels, popOut) = source()
      return PanelTabStrip.models(panels: panels, popOutConversation: popOut)
    })
  }

  /// A strip of any tabs: the row's (`RowTabBar`), a file's (`FileTabBar`).
  init(tabs: @escaping Tabs) {
    self.source = tabs
    super.init(frame: .zero)
    // Since macOS 14 a view draws outside its bounds unless it clips (item 104658); the
    // tabs past the track's end are clipped with it.
    clipsToBounds = true
    setAccessibilityElement(true)
    setAccessibilityRole(.tabGroup)
    setAccessibilityLabel("Tabs")
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: ColumnHeaderLook.height)
  }

  /// New panels (the pane's window came, or SwiftUI redrew the bar): rebuilt at once.
  func update(panels: AgentPanels, popOutConversation: (() -> Void)?) {
    update(tabs: { PanelTabStrip.models(panels: panels, popOutConversation: popOutConversation) })
  }

  /// New tabs (SwiftUI redrew the spilled bar): rebuilt at once.
  func update(tabs: @escaping Tabs) {
    source = tabs
    apply()
  }

  /// The tabs, in order (tests).
  var tabViews: [PanelTabView] { tabs }

  /// Where the bar's parts go, for its bounds and tabs now, and the tab under the pointer.
  var geometry: TabBarGeometry {
    TabBarGeometry(
      bounds: bounds, count: tabs.count, front: tabs.firstIndex { $0.isSelected },
      hovered: tabs.firstIndex { $0.isHovering })
  }

  func tearDown() {
    isTornDown = true
    minute?.invalidate()
    minute = nil
  }

  override func draw(_ dirtyRect: NSRect) {
    // Opaque: a bar can lie over another pane, and the tabs' fill is see-through.
    // Its bounds, never the dirty rect, which can reach past them and cover the pane
    // below: Tabs showed one tiny tab and nothing else (item 104658).
    NSColor.windowBackgroundColor.setFill()
    bounds.intersection(dirtyRect).fill()
    // The track, the front lozenge, the hover fill and the hairlines, under the tabs.
    TabBarPainter.paint(geometry)
  }

  override func layout() {
    super.layout()
    let geometry = self.geometry
    // The track is drawn from the bounds: a live resize redraws it rather than stretching
    // the last drawing.
    if geometry.track != drawnTrack {
      drawnTrack = geometry.track
      needsDisplay = true
    }
    let trackEnd = geometry.track.maxX
    for (index, tab) in tabs.enumerated() {
      // A tab past the track's end is cut there, its content clipped with it; one wholly
      // past it is an empty frame at the end.
      let share = geometry.tabs[index]
      let minX = min(share.minX, trackEnd)
      let frame = CGRect(
        x: minX, y: share.minY, width: max(0, min(share.maxX, trackEnd) - minX),
        height: share.height)
      tab.frame = frame
      let local = { (rect: CGRect) in rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
      tab.place(
        content: local(geometry.content(index, hasButtons: tab.hasButtons)),
        close: local(geometry.closeButton(index)), popOut: local(geometry.popOutButton(index)))
    }
  }

  private func apply() {
    show(source())
  }

  /// Shows `models`, reusing the tabs when their number is unchanged. A focused tab that
  /// goes (Delete closed it) hands the keyboard to the tab now at its place (`focusIndex`),
  /// so a keyboard user isn't left on the window (153335).
  func show(_ models: [PanelTabView.Model]) {
    hasProgress = models.contains { $0.progress != nil }
    if tabs.count == models.count {
      for (view, tab) in zip(tabs, models) { view.show(tab) }
    } else {
      let window = window
      let focused = tabs.firstIndex { $0 === window?.firstResponder }
      for view in tabs { view.removeFromSuperview() }
      tabs = models.map { PanelTabView($0) }
      for view in tabs { addSubview(view) }
      setAccessibilityTabs(tabs)
      if let window, let focused, let index = Self.focusIndex(focused: focused, count: tabs.count) {
        window.makeFirstResponder(tabs[index])
      }
    }
    needsLayout = true
    needsDisplay = true
    scheduleMinute()
  }

  /// Which new tab takes the keyboard from the focused tab at `focused`, among `count`: the
  /// one at the same place, else the last; nil when none is left (the strip itself
  /// goes then, and a front that changed gives the keyboard to its content, `focusFront`).
  static func focusIndex(focused: Int, count: Int) -> Int? {
    count > 0 ? min(focused, count - 1) : nil
  }

  /// The tabs the panels show, in order: the pane's own, then Tool Calls' when its column is
  /// in the row. The row's other columns are tabs of the row's bar
  /// (`ItemRowView`), which can name them.
  static func models(panels: AgentPanels, popOutConversation: (() -> Void)?) -> [PanelTabView.Model] {
    let front = panels.front
    var tabs = ownModels(panels: panels, popOutConversation: popOutConversation)
    if let toolCalls = panels.toolCallsTab {
      tabs.append(
        toolCallsModel(
          isSelected: front == toolCalls, hide: { panels.hideToolCalls() },
          select: { panels.select(toolCalls) }))
    }
    return tabs
  }

  /// The pane's own tabs, the conversation column's in the row (153923): its conversation,
  /// then a file session's files. `inFront`: the row has this column in front, so the
  /// pane's front tab shows selected; `select` runs before each tab's own select (the row
  /// brings the column to the front).
  static func ownModels(
    panels: AgentPanels, popOutConversation: (() -> Void)?, inFront: Bool = true,
    select: @escaping () -> Void = {}
  ) -> [PanelTabView.Model] {
    let front = panels.front
    var tabs: [PanelTabView.Model] = []
    if panels.hasConversation {
      let title = panels.title
      let shell = panels.mainShell != nil
      tabs.append(
        PanelTabView.Model(
          title: title, symbol: panels.mainShell.map { _ in SidebarSymbols.shell },
          mark: panels.mainShell.flatMap(UnsandboxedMark.after(shell:)),
          isSelected: inFront && front == .conversation, help: title,
          accessibility: title, progress: shell ? nil : panels.progress,
          popOut: shell ? nil : popOutConversation, close: nil,
          select: {
            select()
            panels.select(.conversation)
          }))
    }
    if panels.viewer != nil {
      for file in panels.files {
        tabs.append(
          fileModel(
            file, among: panels.files, isSelected: inFront && front == .file(file.kind),
            select: {
              select()
              panels.select(.file(file.kind))
            }))
      }
    }
    return tabs
  }

  /// A file's tab: its name, or View or Edit when the file is open in both.
  static func fileModel(
    _ file: ViewerSession, among files: [ViewerSession], isSelected: Bool,
    select: @escaping () -> Void
  ) -> PanelTabView.Model {
    let title = PanelTabBar.fileTitle(of: file, among: files)
    return PanelTabView.Model(
      title: title, symbol: fileSymbol(of: file), isSelected: isSelected, help: file.path,
      accessibility: title == file.name ? file.name : "\(title): \(file.name)",
      progress: nil, popOut: nil, close: nil, select: select)
  }

  /// The agent's Tool Calls tab (design 133730): its ✕ hides it, as the header's button
  /// does.
  static func toolCallsModel(
    isSelected: Bool, hide: @escaping () -> Void, select: @escaping () -> Void
  ) -> PanelTabView.Model {
    PanelTabView.Model(
      title: ToolCallsLook.rowTitle, symbol: ToolCallsLook.symbol, isSelected: isSelected,
      help: "The agent's latest tool call, or the one picked from the transcript",
      accessibility: ToolCallsLook.rowTitle, progress: nil, popOut: nil, close: hide,
      select: select)
  }

  /// A file session's icon, as its row and tab show it.
  static func fileSymbol(of file: ViewerSession) -> String {
    file.editor != nil ? EditorRowMark.editorSymbol : ViewerPresentation.symbol(file.format)
  }

  /// A side slot's tab: its shell's icon, or a file's; its ✕, and its pop-out if it has one.
  static func slotModel(
    title: String, shell: ShellPlace?, isSelected: Bool, popOut: (() -> Void)?,
    close: @escaping () -> Void, select: @escaping () -> Void
  ) -> PanelTabView.Model {
    PanelTabView.Model(
      title: title, symbol: shell.map { _ in SidebarSymbols.shell } ?? "sidebar.right",
      mark: shell.flatMap { UnsandboxedMark.after(shell: $0.name) }, isSelected: isSelected,
      help: "\(title), in a content column", accessibility: title,
      progress: nil, popOut: popOut, close: close, select: select)
  }

  private func scheduleMinute() {
    let wanted = hasProgress && window != nil && !isTornDown
    if !wanted {
      minute?.invalidate()
      minute = nil
    } else if minute == nil {
      minute = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          for tab in self?.tabs ?? [] { tab.refresh() }
        }
      }
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    scheduleMinute()
  }
}

/// One tab of the strip, its frame its share of the track (cut at the track's end). It
/// draws nothing itself: the strip draws its lozenge or hover fill. An optional ✕ (a
/// slot's) is pinned at its left edge and an optional pop-out at its right, both shown on
/// hover. Between them, one centred group: the optional icon, the name (regular weight,
/// its middle cut short; bright in front, dim behind), the optional mark after the name
/// (the unsandboxed shell's triangle, `UnsandboxedMark`) and the agent's progress bar
/// (`TabGroupLayout`). To accessibility it is a radio button, selected in front, with the
/// buttons as its actions; with keyboard navigation on, Tab reaches it and keys stand in
/// for the buttons (153335).
@MainActor
final class PanelTabView: PaneHoverView {
  struct Model {
    var title: String
    var symbol: String?
    /// A symbol after the name, in the caution yellow: the unsandboxed shell's triangle.
    var mark: String? = nil
    var isSelected: Bool
    var help: String
    var accessibility: String
    var progress: HarnessAgentProgress?
    var popOut: (() -> Void)?
    var close: (() -> Void)?
    var select: () -> Void
  }

  private var model: Model
  private let closeButton = PaneChromeButton(
    symbol: ColumnHeaderLook.closeSymbol, title: SlotHeader.closeTitle)
  private let icon = NSImageView()
  private let title = PaneChrome.label()
  private let markView = NSImageView()
  private let popOutButton = PaneChromeButton(
    symbol: ColumnHeaderLook.popOutSymbol, title: ColumnHeaderLook.popOutTitle)
  private let bar = PaneProgressBar(width: ColumnHeaderLook.progressWidth / 2)
  /// Where the strip put the group's room and the buttons, in the tab's own coordinates.
  private var room = CGRect.zero
  private var closePlace = CGRect.zero
  private var popOutPlace = CGRect.zero
  /// The hover the strip last drew.
  private var drawnHover = false

  init(_ model: Model) {
    self.model = model
    super.init(frame: .zero)
    icon.contentTintColor = .secondaryLabelColor
    icon.symbolConfiguration = .init(textStyle: .callout, scale: .small)
    icon.setAccessibilityElement(false)
    markView.contentTintColor = UnsandboxedMark.color
    markView.symbolConfiguration = .init(textStyle: .callout, scale: .small)
    markView.setAccessibilityElement(false)
    markView.toolTip = UnsandboxedMark.help
    title.font = PaneChrome.font
    // Its share may be cut at the track's end (`PanelTabStrip.layout`).
    clipsToBounds = true
    closeButton.onPress = { [weak self] in self?.model.close?() }
    popOutButton.onPress = { [weak self] in self?.model.popOut?() }
    for view in [icon, title, markView, bar, closeButton, popOutButton] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    show(model)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func show(_ model: Model) {
    self.model = model
    title.stringValue = model.title
    title.textColor = model.isSelected ? .labelColor : .secondaryLabelColor
    toolTip = model.help
    setAccessibilityLabel(model.accessibility)
    setAccessibilitySelected(model.isSelected)
    setAccessibilityValue(model.isSelected ? 1 : 0)
    icon.image = model.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    markView.image = model.mark.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    // `show` sets the bar's `isHidden`; `layout()`, run after it, has the last word.
    bar.show(model.progress)
    hoverChanged()
    needsLayout = true
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    noteFocusRingMaskChanged()
  }

  /// In front (the strip's front index).
  var isSelected: Bool { model.isSelected }

  /// Has a ✕ or a pop-out, so its group keeps a button's room on each side.
  var hasButtons: Bool { model.close != nil || model.popOut != nil }

  /// The tab's name (tests).
  var titleView: NSTextField { title }
  /// The icon, the mark after the name and the progress bar (tests).
  var iconView: NSView { icon }
  var markImageView: NSImageView { markView }
  var progressView: NSView { bar }
  /// The ✕ and the pop-out (tests).
  var closeView: NSView { closeButton }
  var popOutView: NSView { popOutButton }

  /// The strip's places for the group's room and the buttons, in the tab's coordinates.
  func place(content: CGRect, close: CGRect, popOut: CGRect) {
    room = content
    closePlace = close
    popOutPlace = popOut
    needsLayout = true
  }

  /// The minute's re-read of the bar's staleness.
  func refresh() {
    bar.show(model.progress)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let hasIcon = icon.image != nil
    let hasProgress = model.progress?.fraction != nil
    let group = TabGroupLayout(
      room: room, icon: hasIcon ? icon.intrinsicContentSize : nil,
      name: Self.naturalSize(title), mark: markView.image != nil ? markView.intrinsicContentSize : nil,
      progress: hasProgress ? bar.intrinsicContentSize : nil)
    icon.isHidden = group.icon == nil
    icon.frame = group.icon ?? .zero
    title.frame = group.name
    markView.isHidden = group.mark == nil
    markView.frame = group.mark ?? .zero
    bar.isHidden = group.progress == nil
    bar.frame = group.progress ?? .zero
    closeButton.frame = closePlace
    popOutButton.frame = popOutPlace
    hoverChanged()
  }

  /// The name's whole width, from its cell (044916): a truncating label's intrinsic size can
  /// come back narrower than its text, which cut names short in wide tabs. Rounded up, so
  /// the frame never falls a fraction short of the text and truncates it.
  static func naturalSize(_ label: NSTextField) -> CGSize {
    let cell = label.cell?.cellSize ?? .zero
    let intrinsic = label.intrinsicContentSize
    return CGSize(width: max(cell.width, intrinsic.width).rounded(.up), height: intrinsic.height)
  }

  override func hoverChanged() {
    closeButton.isHidden = model.close == nil || !isHovering
    popOutButton.isHidden = model.popOut == nil || !isHovering
    // The strip draws the hover fill under the tabs.
    if isHovering != drawnHover {
      drawnHover = isHovering
      superview?.needsDisplay = true
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    // The buttons take their own clicks; anywhere else on the tab selects it.
    return hit is NSButton ? hit : self
  }

  override func mouseDown(with event: NSEvent) { model.select() }

  override func accessibilityPerformPress() -> Bool {
    model.select()
    return true
  }

  // MARK: Close and Pop Out for VoiceOver and the keyboard (153335)

  /// The hover buttons as VoiceOver's actions, under the buttons' own names: one for each
  /// the model sets.
  override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
    var actions: [NSAccessibilityCustomAction] = []
    if model.close != nil {
      actions.append(
        NSAccessibilityCustomAction(name: SlotHeader.closeTitle) { [weak self] in
          MainActor.assumeIsolated { self?.model.close?() }
          return true
        })
    }
    if model.popOut != nil {
      actions.append(
        NSAccessibilityCustomAction(name: ColumnHeaderLook.popOutTitle) { [weak self] in
          MainActor.assumeIsolated { self?.model.popOut?() }
          return true
        })
    }
    return actions
  }

  /// Keyboard navigation is on (System Settings › Keyboard): only then does Tab reach a
  /// tab. A seam for the tests.
  static var keyboardNavigation: @MainActor () -> Bool = { NSApp?.isFullKeyboardAccessEnabled ?? false }

  /// Not on a click, which would take the keyboard from the composer.
  override var acceptsFirstResponder: Bool {
    Self.keyboardNavigation() && NSApp?.currentEvent?.type != .leftMouseDown
  }
  override var canBecomeKeyView: Bool { Self.keyboardNavigation() }

  /// The system focus ring, round the front lozenge's shape.
  override var focusRingMaskBounds: NSRect { bounds }

  override func drawFocusRingMask() {
    TabBarPainter.capsule(bounds.insetBy(dx: TabBarLook.frontInset, dy: TabBarLook.frontInset))
      .fill()
  }

  override func keyDown(with event: NSEvent) {
    if !performKey(event) { super.keyDown(with: event) }
  }

  /// A focused tab's keys: Space brings it to the front, Delete (or Forward Delete)
  /// closes it, Option-Return moves it to a new window, each only when the model sets it.
  /// False for any other key, which goes on up the responder chain.
  @discardableResult
  func performKey(_ event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let action: (() -> Void)? =
      switch (event.charactersIgnoringModifiers, modifiers) {
      case (" ", []): model.select
      case (Self.delete, []), (Self.forwardDelete, []): model.close
      case ("\r", [.option]), (Self.enter, [.option]): model.popOut
      default: nil
      }
    guard let action else { return false }
    action()
    return true
  }

  private static let delete = String(UnicodeScalar(UInt8(NSDeleteCharacter)))
  private static let forwardDelete = String(Character(UnicodeScalar(NSDeleteFunctionKey)!))
  private static let enter = String(UnicodeScalar(UInt8(NSEnterCharacter)))
}

/// A tab's centred group (the Finder tabs design, step 2): the icon, the name, the mark
/// after it (macs-16) and the progress, in that order, `gap` apart, centred in the room the
/// geometry leaves. As the room narrows, the progress goes first, then the icon, then the
/// name is cut short; the mark stays, since it says the shell is unsandboxed.
struct TabGroupLayout: Equatable {
  /// The space between the group's parts.
  static let gap: CGFloat = 4

  /// Each part's frame; nil for a part the tab hasn't, or that no longer fits.
  let icon: CGRect?
  let name: CGRect
  let mark: CGRect?
  let progress: CGRect?

  init(room: CGRect, icon: CGSize?, name: CGSize, mark: CGSize? = nil, progress: CGSize?) {
    func width(_ parts: [CGSize?]) -> CGFloat {
      let shown = parts.compactMap { $0 }
      return shown.reduce(0) { $0 + $1.width } + Self.gap * CGFloat(max(0, shown.count - 1))
    }
    // `size.width`, not `width`: `width` standardises, so a room of -6 would read as 6.
    let roomWidth = max(0, room.size.width)
    var icon = icon
    var progress = progress
    if width([icon, name, mark, progress]) > roomWidth { progress = nil }
    if width([icon, name, mark, progress]) > roomWidth { icon = nil }
    let markRoom = mark.map { $0.width + Self.gap } ?? 0
    let named = CGSize(width: max(0, min(name.width, roomWidth - markRoom)), height: name.height)
    var x = (room.midX - width([icon, named, mark, progress]) / 2).rounded()
    func next(_ size: CGSize) -> CGRect {
      let frame = CGRect(
        x: x, y: (room.midY - size.height / 2).rounded(), width: size.width, height: size.height)
      x += size.width + Self.gap
      return frame
    }
    self.icon = icon.map(next)
    self.name = next(named)
    self.mark = mark.map(next)
    self.progress = progress.map(next)
  }
}
