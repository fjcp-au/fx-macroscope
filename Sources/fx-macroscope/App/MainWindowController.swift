import AppKit
import Observation
import SwiftUI
import MacsModel
import MacsSharedCore

/// The main window's AppKit root (macs-3, AppKit 4, item 113358): a split view controller
/// with Favourites (column 0), the list (column 1, an outline view) beside it, then the
/// detail (columns 2+); and an AppKit toolbar over columns 1 onward: Back and Forward (one
/// group), the title, the filter, and the arrangement switch, which overflows first while
/// the filter stays. Column 0 and the detail are still SwiftUI, hosted inside their split
/// items (`WindowColumn`), so no hosting view sits at the window's root; the banners are
/// AppKit's (`DetailBanners`, macs-7), over columns 1 onward as the toolbar is (item 044500).
///
/// - **Favourites is a plain column** (160821, 044406): not AppKit's sidebar, which on the
///   macOS 27 SDK floats on glass apart from the window, with no line at its edge and the
///   title bar split at it.
/// - **One title bar** (`TitleBarBand`) runs the window's whole width, over Favourites too;
///   the window colour (`FavouritesColumnView`) shows below it.
@MainActor
final class MainSplitViewController: NSSplitViewController {
  let model: AppModel
  let manager: WindowManager
  /// The window's own part of the model (macs-19): its selection, its folders, its
  /// panels. Every column, the toolbar and the sheets read the model through it.
  let macroWindow: MacroWindow
  /// The window's toolbar and title; the toolbar holds its delegate weakly, so it lives here.
  let toolbar: MainWindowToolbar
  /// The window's sheets (macs-7), put up as the model asks for them.
  let sheets: ModelSheets
  /// The banners (the quit wait's, the update's), under the title bar from column 1's edge
  /// to the window's, as the toolbar is; never over Favourites (item 044500). The list and
  /// the detail start below them (`placeBanners`).
  let banners: DetailBanners
  /// The banners' leading edge, from the split view's: the first shown column after
  /// Favourites.
  private var bannersLeading: NSLayoutConstraint?
  /// The title bar's band, the window's whole width (item 160821).
  let titleBand = TitleBarBand()
  /// Favourites' width in a new window, and its widest (View › Hide Favourites hides it).
  static let favouritesWidth: CGFloat = 180
  static let favouritesMaximum: CGFloat = 240
  /// Favourites' narrowest (tour finding 57): its heading, with as much room after it as
  /// the sidebar leaves before it. Dragged narrower than this, it hides.
  static let favouritesMinimum: CGFloat = {
    let heading = NSAttributedString(
      string: FavouritesColumnView.heading,
      attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .bold)])
    return ceil(heading.size().width + 2 * MainSplitViewController.favouritesHeadingInset)
  }()
  /// The room left of the heading's first letter in a sidebar list.
  static let favouritesHeadingInset: CGFloat = 18
  /// The list's width in a new window; a macrospace's saved width replaces it
  /// (`SidebarWidthKeeper`).
  static let sidebarWidth: CGFloat = 300
  /// The list's narrowest and widest; its widest is wide enough for all its columns (tour
  /// finding 82), and the detail's narrowest caps it in a smaller window.
  static let sidebarMinimum: CGFloat = 220
  static let sidebarMaximum: CGFloat = 800
  /// The window's smallest content height.
  static let minimumContentHeight: CGFloat = 500

  /// The window's smallest content size for the columns shown (104631): each shown left
  /// column's narrowest, the detail's narrowest, and a divider beside each left column. A
  /// hidden column adds nothing.
  static func smallestContentSize(favouritesHidden: Bool, navigationHidden: Bool) -> NSSize {
    var width = detailMinimum
    if !favouritesHidden { width += favouritesMinimum + dividerWidth }
    if !navigationHidden { width += sidebarMinimum + dividerWidth }
    return NSSize(width: width, height: minimumContentHeight)
  }

  /// Sets the window's smallest size from the columns shown, and widens a window narrower
  /// than it (AppKit doesn't). `favouritesHidden` and `navigationHidden` give a slide's
  /// target; nil reads the column as it is now.
  func updateMinimumSize(favouritesHidden: Bool? = nil, navigationHidden: Bool? = nil) {
    guard let window = view.window else { return }
    let size = Self.smallestContentSize(
      favouritesHidden: favouritesHidden ?? favouritesItem?.isCollapsed ?? false,
      navigationHidden: navigationHidden ?? navigationItem?.isCollapsed ?? false)
    // Set only on a change: this runs on every step of a live resize.
    if window.contentMinSize != size { window.contentMinSize = size }
    let current = window.contentRect(forFrameRect: window.frame).size
    if current.width < size.width || current.height < size.height {
      window.setContentSize(
        NSSize(width: max(current.width, size.width), height: max(current.height, size.height)))
    }
  }
  /// The thin divider between the columns.
  static let dividerWidth: CGFloat = 1
  /// The detail's narrowest. The window's smallest size holds it beside each shown column's
  /// narrowest (`smallestContentSize`); a wider column takes what a wider window leaves.
  static let detailMinimum: CGFloat = 300

  /// `window` is the window's part; nil takes the model's active one (a model's first
  /// window, or a test's). `updateWatch` is the app's own, or a test's.
  init(
    model: AppModel, manager: WindowManager, window: MacroWindow? = nil,
    updateWatch: AppUpdateWatch = .shared
  ) {
    self.model = model
    self.manager = manager
    let part = window ?? model.macroWindow
    macroWindow = part
    toolbar = MainWindowToolbar(model: model, window: part)
    sheets = ModelSheets(model: model, manager: manager, window: part)
    banners = DetailBanners(model: model, manager: manager, updateWatch: updateWatch)
    super.init(nibName: nil, bundle: nil)
    // Tells us after each layout, to cut its dividers at the banners (item 092924).
    splitView = BannerSplitView(frame: .zero)
    // The toolbar's items start at Favourites' edge (160821).
    toolbar.splitView = splitView
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.frame = NSRect(x: 0, y: 0, width: 1200, height: 640)
    // Only the items are panes: the banners lie over them (item 044500).
    splitView.arrangesAllSubviews = false
    let column0 = Self.host(
      WindowColumn(model: model, manager: manager, window: macroWindow) { FavouritesColumnView() })
    column0.view.frame = NSRect(x: 0, y: 0, width: Self.favouritesWidth, height: 640)
    // Each column in a title-bar drag container (110138): the whole title bar moves the window.
    // A plain item, not a sidebar (160821, 044406): the title bar runs over it, and its edge
    // shows the split view's line.
    let favourites = NSSplitViewItem(viewController: TitleBarDragController(column0))
    favourites.minimumThickness = Self.favouritesMinimum
    favourites.maximumThickness = Self.favouritesMaximum
    favourites.canCollapse = true
    // A sidebar's hold (260), which the plain item lost (regression 071628): above the
    // detail's 250, so a drag of column 1's divider, or a width put back, moves column 1
    // and the detail, never column 0.
    favourites.holdingPriority = NSLayoutConstraint.Priority(260)
    // The window's own, when it has one (macs-21); otherwise `SidebarWidthKeeper` puts back
    // the macrospace's.
    favourites.isCollapsed = macroWindow.favouritesHidden ?? false
    let navigator = ListNavigatorController(model: model, manager: manager, window: macroWindow)
    navigator.view.frame = NSRect(x: 0, y: 0, width: Self.sidebarWidth, height: 640)
    let list = NSSplitViewItem(contentListWithViewController: TitleBarDragController(navigator))
    list.minimumThickness = Self.sidebarMinimum
    list.maximumThickness = Self.sidebarMaximum
    // View › Hide Navigation ⌃⌘S collapses it (macs-21).
    list.canCollapse = true
    list.isCollapsed = macroWindow.navigationHidden
    let detail = NSSplitViewItem(
      viewController: TitleBarDragController(DetailContainerController(
        content: Self.host(
          WindowColumn(model: model, manager: manager, window: macroWindow) { ContentView() }),
        model: model, window: macroWindow)))
    detail.minimumThickness = Self.detailMinimum
    addSplitViewItem(favourites)
    addSplitViewItem(list)
    addSplitViewItem(detail)
    addBanners()
  }

  // MARK: The banners over columns 1 onward (item 044500)

  /// Lays the banners over the columns, under the title bar, and keeps their leading edge
  /// at column 1's as the columns are dragged, hidden and shown.
  private func addBanners() {
    // The title bar's band (item 160821): from the split view's top to the title bar's
    // bottom, under the toolbar's items, the window's whole width.
    splitView.addSubview(titleBand)
    NSLayoutConstraint.activate([
      titleBand.leadingAnchor.constraint(equalTo: splitView.leadingAnchor),
      titleBand.trailingAnchor.constraint(equalTo: splitView.trailingAnchor),
      titleBand.topAnchor.constraint(equalTo: splitView.topAnchor),
      titleBand.bottomAnchor.constraint(equalTo: splitView.safeAreaLayoutGuide.topAnchor),
    ])
    splitView.addSubview(banners)
    let leading = banners.leadingAnchor.constraint(equalTo: splitView.leadingAnchor)
    bannersLeading = leading
    NSLayoutConstraint.activate([
      leading,
      banners.trailingAnchor.constraint(equalTo: splitView.trailingAnchor),
      banners.topAnchor.constraint(equalTo: splitView.safeAreaLayoutGuide.topAnchor),
    ])
    // A banner shown or hidden: lay the banners out, then move the columns (item 004816).
    banners.onShownChange = { [weak self] in
      guard let self else { return }
      view.layoutSubtreeIfNeeded()
      placeBanners()
    }
    (splitView as? BannerSplitView)?.onLayout = { [weak self] in self?.cutDividers() }
    (splitView as? BannerSplitView)?.onDividerDoubleClick = { [weak self] index in
      self?.shareNavigationAndContent(divider: index) ?? false
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(columnsResized), name: NSSplitView.didResizeSubviewsNotification,
      object: splitView)
  }

  @objc private func columnsResized(_ note: Notification) { placeBanners() }

  override func viewDidLayout() {
    super.viewDidLayout()
    placeBanners()
  }

  /// Favourites' right edge in the window; nil while it is hidden. The toolbar's items
  /// start there (`OutsideFavouritesEdgeTests`), and its line runs down from the title bar's.
  var favouritesEdge: CGFloat? {
    guard let item = splitViewItems.first, !item.isCollapsed,
      let column = splitView.arrangedSubviews.first
    else { return nil }
    return column.convert(column.bounds, to: nil).maxX
  }

  /// Puts the banners' leading edge at the first shown column after Favourites, and starts
  /// the columns under them below them: each column's content's safe area grows by their
  /// height, as the detail's did (macs-7); AppKit adds a view's `additionalSafeAreaInsets`
  /// to its subviews' safe area, not its own. Set only on a change, since each set lays out
  /// again.
  func placeBanners() {
    let leading = Self.bannersLeading(items: splitViewItems, columns: splitView.arrangedSubviews)
    // The split view doesn't apply a new constant to a subview that isn't one of its items
    // until something else lays it out, so the banners trailed the columns by a change:
    // the frame is set here too, and the constraint agrees with it. The band, from the
    // window's left edge, likewise.
    if let bannersLeading, bannersLeading.constant != leading { bannersLeading.constant = leading }
    for (view, start) in [(banners as NSView, leading), (titleBand, 0)] {
      let width = splitView.bounds.width - start
      if view.frame.minX != start || view.frame.width != width {
        view.frame = NSRect(x: start, y: view.frame.minY, width: width, height: view.frame.height)
      }
    }
    let height = banners.shownHeight
    for item in splitViewItems.dropFirst() {
      let column = item.viewController.view
      if column.additionalSafeAreaInsets.top != height {
        column.additionalSafeAreaInsets = NSEdgeInsets(top: height, left: 0, bottom: 0, right: 0)
      }
    }
    cutDividers()
  }

  /// Stops the dividers at the banners' bottom edge (item 092924), or the title bar's band's
  /// with no banner shown (item 160821): Favourites' too, which the band covers (044406).
  func cutDividers() {
    DividerCut.cut(splitView, under: banners.shownHeight > 0 ? [titleBand, banners] : [titleBand])
  }

  /// Where the banners start, in the split view: the leading edge of the first shown column
  /// after Favourites (the list's, else the detail's); the split view's own with none.
  static func bannersLeading(items: [NSSplitViewItem], columns: [NSView]) -> CGFloat {
    for index in items.indices.dropFirst() where !items[index].isCollapsed && columns.indices.contains(index) {
      return columns[index].frame.minX
    }
    return 0
  }

  /// Keeps column 1's divider within column 1's limits, measured from column 0's edge as it
  /// is now (item 20261129232227). Left alone, a drag past column 1's narrowest or widest
  /// pushes column 0's divider along, resizing column 0; only column 0's own divider does.
  /// It also leaves the detail its narrowest, since the list's widest may be more than the
  /// window has room for (tour finding 82).
  override func splitView(
    _ splitView: NSSplitView, constrainSplitPosition proposed: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    // AppKit's header doesn't promise `NSSplitViewController` implements it: ask first.
    let position =
      Self.superConstrains
      ? super.splitView(splitView, constrainSplitPosition: proposed, ofSubviewAt: dividerIndex)
      : proposed
    guard dividerIndex == 1, splitViewItems.count > 1, !splitViewItems[1].isCollapsed else {
      return position
    }
    let list = splitViewItems[1]
    let start = splitView.arrangedSubviews[1].frame.minX
    let room = splitView.bounds.width - splitView.dividerThickness - Self.detailMinimum
    return Self.clamp(
      position, from: start + list.minimumThickness, to: min(start + list.maximumThickness, room))
  }

  private static let superConstrains = NSSplitViewController.instancesRespond(
    to: #selector(NSSplitViewDelegate.splitView(_:constrainSplitPosition:ofSubviewAt:)))

  /// The columns' thin dividers take a drag, and show the resize pointer, a few points
  /// either side of their line (item 085332, `PanelDivider`). A divider beside a collapsed
  /// column (Favourites hidden) keeps AppKit's rect, so the list's edge starts no drag.
  override func splitView(
    _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
    forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int
  ) -> NSRect {
    let proposed = super.splitView(
      splitView, effectiveRect: proposedEffectiveRect, forDrawnRect: drawnRect,
      ofDividerAt: dividerIndex)
    let beside = splitViewItems.indices.filter { $0 == dividerIndex || $0 == dividerIndex + 1 }
    guard !beside.contains(where: { splitViewItems[$0].isCollapsed }) else { return proposed }
    return PanelDivider.grabRect(proposed, drawn: drawnRect, vertical: splitView.isVertical)
  }

  /// A double-click on the divider between the navigation list and the detail (item
  /// 044341): the two get equal widths, within the list's limits and the detail's least,
  /// and the content's columns keep their share of the detail. Any other divider, or one
  /// beside a hidden column, is left to AppKit (false).
  func shareNavigationAndContent(divider index: Int) -> Bool {
    guard index == 1, splitViewItems.count > 2,
      !splitViewItems[1].isCollapsed, !splitViewItems[2].isCollapsed
    else { return false }
    let list = splitView.arrangedSubviews[1].frame
    let detail = splitView.arrangedSubviews[2].frame
    let both = detail.maxX - list.minX - splitView.dividerThickness
    let width = ColumnShare.equalList(
      both: both, minimum: splitViewItems[1].minimumThickness,
      maximum: splitViewItems[1].maximumThickness, detailMinimum: Self.detailMinimum)
    // The content panel lies `PanelDivider.grab` in from the detail's edge (`DetailView`).
    let content = { (detail: CGFloat) in detail - PanelDivider.grab }
    model.within(macroWindow) {
      model.scaleContentColumns(
        from: content(detail.width), to: content(both - width))
    }
    splitView.setPosition(list.minX + width, ofDividerAt: 1)
    return true
  }

  /// `value` within `low` to `high` (`high` below `low` means no upper limit).
  static func clamp(_ value: CGFloat, from low: CGFloat, to high: CGFloat) -> CGFloat {
    let upper = high >= low ? min(value, high) : value
    return max(low, upper)
  }

  /// Favourites (column 0), which View › Hide Favourites hides and shows.
  var favouritesItem: NSSplitViewItem? { splitViewItems.first }

  /// The navigation list (column 1), which View › Hide Navigation ⌃⌘S hides and shows
  /// (macs-21).
  var navigationItem: NSSplitViewItem? { splitViewItems.count > 1 ? splitViewItems[1] : nil }

  /// True while Favourites slides in or out: its widths then are no width to keep.
  var favouritesAnimating: Bool { slides[0]?.going == true }
  /// True while the navigation list slides in or out: its widths then are no width to keep.
  var navigationAnimating: Bool { slides[1]?.going == true }
  /// Called once Favourites has finished hiding or showing (`SidebarWidthKeeper` saves it).
  var favouritesSettled: (() -> Void)?

  /// Hides Favourites, or shows it again, in this window alone.
  func toggleFavourites() { slide(column: 0) }
  /// Hides the navigation list, or shows it again, in this window alone (macs-21).
  func toggleNavigation() { slide(column: 1) }

  /// A column's slides, counted so an earlier slide's end doesn't settle a later one.
  private struct Slide {
    var count = 0
    var going = false
  }
  /// Each column's slides, by its index.
  private var slides: [Int: Slide] = [:]

  /// Slides a column shut, or open again. It settles when the slide's completion comes, or
  /// a little after the slide's time if it never does: AppKit doesn't always call it (never
  /// in the test process, by `OutsideFavouritesSlideTests`), and then the hiding was never
  /// saved.
  private func slide(column: Int) {
    guard splitViewItems.indices.contains(column) else { return }
    let item = splitViewItems[column]
    var next = slides[column] ?? Slide()
    next.count += 1
    next.going = true
    slides[column] = next
    // A column about to show makes room first; one hiding gives it up at its end.
    if item.isCollapsed {
      updateMinimumSize(
        favouritesHidden: column == 0 ? false : nil, navigationHidden: column == 1 ? false : nil)
    }
    let count = next.count
    var duration: TimeInterval = 0.25
    NSAnimationContext.runAnimationGroup { context in
      duration = context.duration
      item.animator().isCollapsed = !item.isCollapsed
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated { self?.settle(column: column, count) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.2) { [weak self] in
      MainActor.assumeIsolated { self?.settle(column: column, count) }
    }
  }

  /// A column has finished sliding: once a slide, whichever of its ends comes first.
  private func settle(column: Int, _ count: Int) {
    guard var slide = slides[column], slide.going, slide.count == count else { return }
    slide.going = false
    slides[column] = slide
    keepHidden()
    if column == 0 { favouritesSettled?() }
  }

  /// Copies whether each column is hidden into the window's part (macs-21), where the View
  /// menu and a new window from this one read it. Not while a column slides.
  func keepHidden() {
    guard !slides.values.contains(where: \.going) else { return }
    updateMinimumSize()
    // Set only on a change: every set wakes the window's observers.
    if let item = favouritesItem, macroWindow.favouritesHidden != item.isCollapsed {
      macroWindow.favouritesHidden = item.isCollapsed
    }
    if let item = navigationItem, macroWindow.navigationHidden != item.isCollapsed {
      macroWindow.navigationHidden = item.isCollapsed
    }
  }

  /// A column's hosting controller, sized by its split item rather than by its content,
  /// so SwiftUI's size limits never fight the split view's.
  static func host(_ view: some View) -> NSViewController {
    let host = NSHostingController(rootView: view)
    host.sizingOptions = []
    return host
  }
}

/// A column's SwiftUI content, with the window's model, its part of the model (macs-19),
/// the shared manager and the hosts in the environment. Both columns of every window are
/// built this way. Each view that reads the model wraps its reads in
/// `model.within(window)` with the window from here: a lazy child's body runs outside its
/// parent's.
struct WindowColumn<Content: View>: View {
  let model: AppModel
  let manager: WindowManager
  /// The window's part; nil (a test's bare column) reads the model's active one.
  var window: MacroWindow? = nil
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .environment(model)
      .environment(window)
      .environment(manager)
      .environment(manager.hosts)
  }
}

/// The main window's toolbar and title, in AppKit (macs-3): what the SwiftUI root's
/// toolbar and navigation title gave through scene bridging before. It watches the model and
/// keeps the title, Back and Forward, the filter (`ListFilterControl`) and the arrangement
/// switch up to date.
///
/// The system's title is hidden and the toolbar shows it as an item of its own (tour
/// finding 55): a unified toolbar's title takes the flexible room and pushes every item
/// after it to the far right, but the filter belongs just right of the title.
@MainActor
final class MainWindowToolbar: NSObject, NSToolbarDelegate {
  /// Favourites' edge (160821): a tracking separator on the split view's first divider, so
  /// the items after it start over the list, and the traffic lights keep Favourites' part.
  static let favouritesEdge = NSToolbarItem.Identifier("au.fjcp.fx-macroscope.favourites-edge")
  /// Back and Forward, the system's own buttons in one group (160821), on one surround.
  static let history = NSToolbarItem.Identifier("au.fjcp.fx-macroscope.history")
  /// The window's title, a label just right of Back and Forward.
  static let title = NSToolbarItem.Identifier("au.fjcp.fx-macroscope.title")
  /// The title's widest; a longer one is cut short in the middle.
  static let titleMaximumWidth: CGFloat = 360
  static let arrangement = NSToolbarItem.Identifier("au.fjcp.fx-macroscope.arrangement")
  static let listBar = NSToolbarItem.Identifier("au.fjcp.fx-macroscope.list-bar")

  /// One of Back and Forward, an item of the history group.
  struct HistoryButton: Equatable {
    let identifier: NSToolbarItem.Identifier
    let label: String
    let symbol: String
    let help: String
    let action: Selector
  }

  static let back = HistoryButton(
    identifier: .init("au.fjcp.fx-macroscope.back"), label: "Back", symbol: "chevron.left",
    help: "Back (⌘[)", action: #selector(MainWindowToolbar.goBack))
  static let forward = HistoryButton(
    identifier: .init("au.fjcp.fx-macroscope.forward"), label: "Forward", symbol: "chevron.right",
    help: "Forward (⌘])", action: #selector(MainWindowToolbar.goForward))
  /// Back, then Forward. No shortcuts here: View › Back and Forward carry ⌘[ and ⌘].
  static let historyButtons = [back, forward]

  let model: AppModel
  /// The window's part (macs-19): the toolbar reads, and acts on, this window's selection.
  let macroWindow: MacroWindow
  weak var window: NSWindow?
  /// The window's split view, whose first divider the items start after (160821); with none
  /// (a test's toolbar) they start at the toolbar's own leading edge.
  weak var splitView: NSSplitView?
  private var items: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
  /// Lets the window's title move the window (item 20261130022816).
  private(set) var titleDrag: TitleBarTitleDrag?

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window ?? model.macroWindow
  }

  /// Gives `window` the toolbar and starts keeping it, and the title, in step with the
  /// model.
  func install(in window: NSWindow) {
    self.window = window
    let toolbar = NSToolbar(identifier: "au.fjcp.fx-macroscope.main")
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar
    // The toolbar's title item shows it (tour finding 55); `window.title` still names the
    // window in the Window menu and Mission Control.
    window.titleVisibility = .hidden
    let titleDrag = TitleBarTitleDrag(window: window)
    titleDrag.controls = { [weak self] in self?.controlViews ?? [] }
    self.titleDrag = titleDrag
    // The filter's chosen part is blue only while the window is key (160821).
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(keyChanged), name: name, object: window)
    }
    // The window may be key already: the Default Provider row reads its state once now.
    model.within(macroWindow) { model.refreshMacrospaceDefaultProvider() }
    track()
  }

  @objc private func keyChanged(_ note: Notification) {
    // The macrospace's default may have changed from a shell: the Default Provider row reads
    // it again as the window comes to the front.
    if note.name == NSWindow.didBecomeKeyNotification {
      model.within(macroWindow) { model.refreshMacrospaceDefaultProvider() }
    }
    apply()
  }

  /// Applies the model's state, and again whenever what it read changes; `install` starts
  /// it (the tests, with no window).
  func track() {
    withObservationTracking {
      apply()
    } onChange: { [weak self] in
      Task { @MainActor in self?.track() }
    }
  }

  /// Reads everything it shows first, whether or not the toolbar has made its items yet, so
  /// the tracking registers each read and a later item still follows the model.
  private func apply() {
    let (title, panels) = model.within(macroWindow) { (model.windowTitle, model.selectedPanels) }
    // Read before the item exists too (macs/reviewer R1): the panels' arrangement is
    // tracked only if this read happens, and a change made before the first item would
    // otherwise never reach it.
    let arrangement = panels?.arrangement ?? .columns
    let enabled = PanelArrangementButton.enabled(panels)
    let nav = macroWindow.placeNav
    let history = [Self.back.identifier: nav.canBack, Self.forward.identifier: nav.canForward]
    // The choice waiting to land (`chooseAgentFilter`) is shown at once.
    let filter = macroWindow.agentFilterWaiting ?? macroWindow.agentFilter
    let filterEnabled = model.within(macroWindow) { model.hasMacroSpace }
    window?.title = title
    // The same string as the window's: the title drag (`TitleBarTitleDrag`) finds the label
    // by it.
    if let label = items[Self.title]?.view as? NSTextField, label.stringValue != title {
      label.stringValue = title
      label.toolTip = title
    }
    if let item = items[Self.arrangement] {
      let help = PanelArrangementButton.help(arrangement)
      item.image = NSImage(
        systemSymbolName: PanelArrangementButton.symbol(arrangement), accessibilityDescription: help)
      item.toolTip = help
      item.label = help
      item.isEnabled = enabled
    }
    for (identifier, canGo) in history {
      if let item = items[identifier], item.isEnabled != canGo { item.isEnabled = canGo }
    }
    if let control = filterControl {
      ListFilterControl.show(
        filter, enabled: filterEnabled, key: window.map(\.isKeyWindow) ?? true, in: control)
    }
  }

  /// The arrangement item's tooltip as it stands, for tests.
  var arrangementHelp: String? { items[Self.arrangement]?.toolTip }

  /// The title item's text as it stands, for tests.
  var shownTitle: String? { (items[Self.title]?.view as? NSTextField)?.stringValue }

  /// The title item's label, for tests.
  var titleView: NSView? { items[Self.title]?.view }

  /// Back or Forward's item, for tests.
  func historyItem(_ button: HistoryButton) -> NSToolbarItem? { items[button.identifier] }

  /// The filter's control, once its item is made.
  var filterControl: NSSegmentedControl? { (items[Self.listBar]?.view as? ListFilterControl.Holder)?.control }

  /// The views of every item but the title (the filter): a click in one is the item's, never
  /// the title drag's (160821). Back and Forward have no view of their own: the title drag
  /// knows AppKit's buttons (`TitleBarTitleDrag.holdsControl`).
  var controlViews: [NSView] {
    items.filter { $0.key != Self.title }.compactMap(\.value.view)
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    // No sidebar toggle: View › Hide Favourites hides column 0 (the design).
    (splitView == nil ? [] : [Self.favouritesEdge])
      + [Self.history, Self.title, Self.listBar, .flexibleSpace, Self.arrangement]
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    let item: NSToolbarItem
    switch identifier {
    case Self.favouritesEdge:
      guard let splitView else { return nil }
      return NSTrackingSeparatorToolbarItem(
        identifier: identifier, splitView: splitView, dividerIndex: 0)
    // The system's own buttons in one group (160821): since macOS 26 AppKit draws a group on
    // one rounded surround, as the filter's. It replaced a SwiftUI lozenge of our own.
    case Self.history:
      let group = NSToolbarItemGroup(itemIdentifier: identifier)
      let buttons = Self.historyButtons.map { history in
        button(
          history.identifier, symbol: history.symbol, label: history.label, help: history.help,
          action: history.action)
      }
      for button in buttons { items[button.itemIdentifier] = button }
      group.subitems = buttons
      group.label = "Back/Forward"
      // Not navigational (021403): AppKit puts a navigational item at the bar's leading
      // edge, by the traffic lights, ahead of a tracking separator on a plain column's
      // divider, so Back and Forward sat over Favourites. As a plain item it keeps its
      // place after `favouritesEdge`.
      group.isNavigational = false
      group.autovalidates = false
      group.visibilityPriority = .high
      item = group
    // The window's title, just left of the filter (tour finding 55).
    case Self.title:
      item = NSToolbarItem(itemIdentifier: identifier)
      item.view = Self.titleLabel()
      // Bare text, as Finder's title: since macOS 26 a bordered item with a custom view
      // sits on a glass platter.
      item.isBordered = false
      item.label = "Title"
      item.visibilityPriority = .high
    // Columns or Tabs for the selected item, at the far right (design 5, D6); the first
    // to go into the overflow menu when the window is narrow.
    case Self.arrangement:
      item = button(
        identifier, symbol: PanelArrangementButton.symbol(.columns), label: "Tab View",
        help: "Tab View", action: #selector(switchArrangement))
      item.visibilityPriority = .low
    // The filter, just right of the title: AppKit's control at its own size (160821), in a
    // holder that gives the glass platter room at each end (021404).
    case Self.listBar:
      item = NSToolbarItem(itemIdentifier: identifier)
      item.view = ListFilterControl.Holder(
        ListFilterControl.make(target: self, action: #selector(chooseFilterSegment(_:))))
      item.isBordered = true
      item.label = ViewMenuOwner.visibleItemsTitle
      // The filter is used all the time: it stays in view (the design).
      item.visibilityPriority = .high
      item.menuFormRepresentation = filterMenuItem()
    default:
      return nil
    }
    items[identifier] = item
    apply()
    return item
  }

  private func button(
    _ identifier: NSToolbarItem.Identifier, symbol: String, label: String, help: String, action: Selector
  ) -> NSToolbarItem {
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    item.label = label
    item.toolTip = help
    item.isBordered = true
    item.autovalidates = false
    item.target = self
    item.action = action
    return item
  }

  /// The title's label: bold, as the system's title, cut short in the middle past its
  /// widest. Not editable, so the title drag takes it for the title.
  private static func titleLabel() -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.font = .systemFont(ofSize: 15, weight: .semibold)
    label.lineBreakMode = .byTruncatingMiddle
    label.isSelectable = false
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.widthAnchor.constraint(lessThanOrEqualToConstant: titleMaximumWidth).isActive = true
    return label
  }

  @objc func goBack() { model.within(macroWindow) { model.goBack() } }

  @objc func goForward() { model.within(macroWindow) { model.goForward() } }

  /// A segment of the filter chosen.
  @objc func chooseFilterSegment(_ control: NSSegmentedControl) {
    guard let filter = ListFilterControl.filter(at: control.selectedSegment) else { return }
    model.within(macroWindow) { model.chooseAgentFilter(filter) }
  }

  @objc private func switchArrangement() {
    model.within(macroWindow) { model.toggleArrangement() }
  }

  // MARK: The filter in the overflow menu (macs-8, D5)

  /// The filter's item in the toolbar's overflow menu, when the window is too narrow for
  /// the control: Visible Items, a submenu of the agent filters, the one in force ticked,
  /// then Show or Hide Hidden Files and Show or Hide Services (item 133730), named as the View
  /// menu's (item 140632; `validateMenuItem`).
  func filterMenuItem() -> NSMenuItem {
    let menu = NSMenu(title: ViewMenuOwner.visibleItemsTitle)
    for filter in ListFilterControl.filters {
      let item = NSMenuItem(
        title: filter.title, action: #selector(chooseAgentFilter(_:)), keyEquivalent: "")
      item.representedObject = filter.rawValue
      item.target = self
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let hidden = NSMenuItem(
      title: ViewMenuOwner.hiddenFilesTitle(shown: false), action: #selector(toggleHiddenFiles(_:)),
      keyEquivalent: "")
    hidden.target = self
    menu.addItem(hidden)
    let idle = NSMenuItem(
      title: ViewMenuOwner.idleAgentsTitle(shown: false), action: #selector(toggleIdleAgents(_:)),
      keyEquivalent: "")
    idle.target = self
    menu.addItem(idle)
    let services = NSMenuItem(
      title: ViewMenuOwner.servicesTitle(shown: true), action: #selector(toggleServices(_:)),
      keyEquivalent: "")
    services.target = self
    menu.addItem(services)
    let holder = NSMenuItem(title: ViewMenuOwner.visibleItemsTitle, action: nil, keyEquivalent: "")
    holder.submenu = menu
    return holder
  }

  @objc func chooseAgentFilter(_ item: NSMenuItem) {
    guard let filter = ViewMenuOwner.filter(of: item) else { return }
    model.within(macroWindow) { model.setAgentFilter(filter) }
  }

  @objc func toggleHiddenFiles(_ item: NSMenuItem) {
    model.within(macroWindow) { model.setShowsHiddenFiles(!macroWindow.showsHiddenFiles) }
  }

  @objc func toggleIdleAgents(_ item: NSMenuItem) {
    model.within(macroWindow) { model.setShowsIdleAgents(!macroWindow.showsIdleAgents) }
  }

  @objc func toggleServices(_ item: NSMenuItem) {
    model.within(macroWindow) { model.setShowsServices(!macroWindow.showsServices) }
  }
}

extension MainWindowToolbar: NSMenuItemValidation {
  /// The overflow menu's tick and titles, read when it opens; nothing to choose without a
  /// macrospace.
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(chooseAgentFilter(_:)):
      item.state = ViewMenuOwner.filter(of: item) == macroWindow.agentFilter ? .on : .off
    case #selector(toggleHiddenFiles(_:)):
      item.title = ViewMenuOwner.hiddenFilesTitle(shown: macroWindow.showsHiddenFiles)
    case #selector(toggleIdleAgents(_:)):
      item.title = ViewMenuOwner.idleAgentsTitle(shown: macroWindow.showsIdleAgents)
    case #selector(toggleServices(_:)):
      item.title = ViewMenuOwner.servicesTitle(shown: macroWindow.showsServices)
    default:
      return true
    }
    return model.within(macroWindow) { model.hasMacroSpace }
  }
}
