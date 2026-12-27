import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The main window's columns, by their frames, in a window that is never shown: the title
/// bar stays the system's with a window colour (item 20261201002827), and column 1's
/// divider leaves column 0's width alone (item 20261129232227). `OutsideWindowColumnsTests`
/// looks at the colour's pixels in the Favourites column.
@MainActor
struct MainWindowColumnsTests {
  let manager: WindowManager
  let model: AppModel

  init() {
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "main-window-columns-\(UUID())")!)
    model = manager.makeModel()
  }

  /// A window made as `spawnWindow` makes one, laid out at 1200 by 640, on `part` (the
  /// model's active window's part when nil), its banners reading `updateWatch`.
  static func window(
    model: AppModel, manager: WindowManager, part: MacroWindow? = nil,
    updateWatch: AppUpdateWatch = .shared
  ) -> (QuietWindow, MainSplitViewController) {
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1200, height: 640),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.toolbarStyle = .unified
    let root = MainSplitViewController(
      model: model, manager: manager, window: part, updateWatch: updateWatch)
    window.contentViewController = root
    root.toolbar.install(in: window)
    root.updateMinimumSize()  // as `spawnWindow` does (104631)
    window.setContentSize(NSSize(width: 1200, height: 640))
    root.view.layoutSubtreeIfNeeded()
    return (window, root)
  }

  // MARK: The title bar is the system's with a colour (item 20261201002827)

  /// The colour fills the Favourites column now, not a band over the title bar: the window
  /// keeps its standard title bar.
  @Test func aColouredWindowKeepsTheStandardTitleBar() throws {
    let (scratch, root, manager, _) = try WindowColorLookTests.colouredMacrospace()
    defer { _ = scratch }
    let model = try #require(manager.openMacroSpace(at: root))
    #expect(model.windowColor != nil)
    let (window, split) = Self.window(model: model, manager: manager)
    defer { window.close() }
    #expect(split.splitView.arrangedSubviews.count == 3)

    func check(_ when: String) {
      #expect(!window.titlebarAppearsTransparent, "the title bar is opaque (\(when))")
      #expect(split.splitView.safeAreaInsets.top > 0, "the columns sit under the title bar (\(when))")
    }

    check("column 0 shown")
    try #require(split.favouritesItem).isCollapsed = true
    split.view.layoutSubtreeIfNeeded()
    check("column 0 hidden")
  }

  // MARK: Column 1's divider leaves column 0 alone (item 20261129232227)

  /// Where a drag of divider `index` to `proposed` ends, as AppKit's drag asks the split
  /// view's delegate at every step. A drag past column 1's narrowest or widest used to push
  /// column 0's divider along (simulated drags took column 0 from 180 to 150, and to 240);
  /// the drag itself can't run here, since posting mouse events in a test process ends the
  /// test run.
  static func dragged(_ split: NSSplitView, divider index: Int, to proposed: CGFloat) -> CGFloat {
    split.delegate?.splitView?(split, constrainSplitPosition: proposed, ofSubviewAt: index)
      ?? proposed
  }

  @Test func column1sDividerStopsAtColumn1sLimits() throws {
    let (window, root) = Self.window(model: model, manager: manager)
    defer { window.close() }
    let split = root.splitView

    func check(_ when: String) {
      let start = split.arrangedSubviews[1].frame.minX
      // The widest is the list's own, or what leaves the detail its narrowest (finding 82).
      let room = split.bounds.width - split.dividerThickness - MainSplitViewController.detailMinimum - start
      let limits = (MainSplitViewController.sidebarMinimum, min(MainSplitViewController.sidebarMaximum, room))
      for (width, kept): (CGFloat, CGFloat) in [
        (300, 300), (limits.0, limits.0), (120, limits.0), (-50, limits.0), (520, 520), (2000, limits.1),
      ] {
        let position = Self.dragged(split, divider: 1, to: start + width)
        #expect(
          abs(position - (start + kept)) < 0.5,
          "column 1 dragged to \(width) is \(position - start) wide, not \(kept) (\(when))")
      }
    }

    check("column 0 shown")
    // Column 0's own divider isn't held to column 1's limits.
    #expect(Self.dragged(split, divider: 0, to: 210) == 210)
    try #require(root.favouritesItem).isCollapsed = true
    root.view.layoutSubtreeIfNeeded()
    check("column 0 hidden")
  }

  @Test func column1sDividerLeavesColumn0sWidthAlone() {
    let (window, root) = Self.window(model: model, manager: manager)
    defer { window.close() }
    let split = root.splitView
    let columns = split.arrangedSubviews
    let column0 = columns[0].frame.width
    #expect(column0 > 0)

    for width: CGFloat in [360, 240, 390] {
      split.setPosition(columns[1].frame.minX + width, ofDividerAt: 1)
      split.layoutSubtreeIfNeeded()
      #expect(abs(columns[1].frame.width - width) < 0.5, "column 1 takes the drag: \(columns[1].frame.width), not \(width)")
      #expect(abs(columns[0].frame.width - column0) < 0.5, "column 0 keeps \(column0): \(columns[0].frame.width)")
    }

    // Column 0's own divider still resizes it.
    split.setPosition(200, ofDividerAt: 0)
    split.layoutSubtreeIfNeeded()
    #expect(abs(columns[0].frame.width - 200) < 0.5, "column 0's divider resizes it: \(columns[0].frame.width)")
  }

  // MARK: The smallest width follows the columns shown (104631)

  /// A window made with both left columns hidden gets the detail's narrowest from the start.
  @Test func aWindowMadeWithColumnsHiddenStartsSmall() {
    let part = MacroWindow()
    part.favouritesHidden = true
    part.navigationHidden = true
    let (window, _) = Self.window(model: model, manager: manager, part: part)
    defer { window.close() }
    #expect(window.contentMinSize.width == MainSplitViewController.detailMinimum)
  }

  /// Hidden by the items, then settled (`keepHidden`): the exact minimum for each case.
  @Test func settlingSetsTheMinimumForTheColumnsShown() throws {
    let (window, root) = Self.window(model: model, manager: manager)
    defer { window.close() }
    let limits = MainSplitViewController.self
    let fav = try #require(root.favouritesItem)
    let nav = try #require(root.navigationItem)
    let all = limits.detailMinimum + limits.favouritesMinimum + limits.sidebarMinimum
      + 2 * limits.dividerWidth
    #expect(window.contentMinSize.width == all)
    nav.isCollapsed = true
    root.keepHidden()
    #expect(window.contentMinSize.width == limits.detailMinimum + limits.favouritesMinimum + limits.dividerWidth)
    fav.isCollapsed = true
    root.keepHidden()
    #expect(window.contentMinSize.width == limits.detailMinimum)
    #expect(window.contentMinSize.height == limits.minimumContentHeight)
  }

  /// Showing a column in a window at its minimum grows the window to the new minimum.
  @Test func showingAColumnInANarrowWindowGrowsIt() throws {
    let (window, root) = Self.window(model: model, manager: manager)
    defer { window.close() }
    let limits = MainSplitViewController.self
    try #require(root.navigationItem).isCollapsed = true
    try #require(root.favouritesItem).isCollapsed = true
    root.keepHidden()
    window.setContentSize(NSSize(width: limits.detailMinimum, height: 640))
    root.toggleNavigation()
    let wanted = limits.detailMinimum + limits.sidebarMinimum + limits.dividerWidth
    #expect(window.contentMinSize.width == wanted)
    #expect(window.contentRect(forFrameRect: window.frame).width >= wanted)
  }

  // MARK: A wide list gives way as the window narrows (macs-4, macs/reviewer)

  /// With Favourites and the list at their widest (the list's is 800, tour finding 82), the
  /// window still narrows to its smallest: the list gives up width, and the detail keeps its
  /// narrowest.
  @Test func aWideListGivesWayAsTheWindowNarrows() {
    let (window, root) = Self.window(model: model, manager: manager)
    defer { window.close() }
    let split = root.splitView
    let columns = split.arrangedSubviews
    let limits = MainSplitViewController.self
    window.setContentSize(NSSize(width: 1400, height: 640))
    root.view.layoutSubtreeIfNeeded()
    split.setPosition(limits.favouritesMaximum, ofDividerAt: 0)
    split.layoutSubtreeIfNeeded()
    split.setPosition(columns[1].frame.minX + limits.sidebarMaximum, ofDividerAt: 1)
    split.layoutSubtreeIfNeeded()
    #expect(abs(columns[1].frame.width - limits.sidebarMaximum) < 0.5, "the list at its widest: \(columns[1].frame.width)")

    let smallest = window.contentMinSize.width
    window.setContentSize(NSSize(width: smallest, height: 640))
    root.view.layoutSubtreeIfNeeded()
    #expect(abs(split.bounds.width - smallest) < 0.5, "the window narrows to \(smallest): \(split.bounds.width)")
    #expect(columns[1].frame.width < limits.sidebarMaximum, "the list gives way: \(columns[1].frame.width)")
    #expect(columns[1].frame.width >= limits.sidebarMinimum - 0.5, "to no less than its narrowest")
    #expect(columns[2].frame.width >= limits.detailMinimum - 0.5, "the detail keeps its narrowest: \(columns[2].frame.width)")
    #expect(columns[2].frame.maxX <= split.bounds.maxX + 0.5, "every column fits the window")
  }

  // MARK: The banners span column 1 onward (item 044500)

  /// The window's banners, wherever they sit in its views.
  static func banners(in view: NSView) -> DetailBanners? {
    if let banners = view as? DetailBanners { return banners }
    for sub in view.subviews {
      if let found = banners(in: sub) { return found }
    }
    return nil
  }

  /// The list's scroll view, in column 1.
  static func listScroll(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView, scroll.documentView is NSOutlineView { return scroll }
    for sub in view.subviews {
      if let found = listScroll(in: sub) { return found }
    }
    return nil
  }

  /// The app file's identity, as a test's update watch reads it.
  final class IdentityBox {
    var identity: BinaryIdentity? = BinaryIdentity(
      inode: 1, size: 10, modifiedSeconds: 100, modifiedNanoseconds: 0)
  }

  /// An update watch of a test's own, so the app's never shows its banner: updated now, or
  /// once `replace` is called.
  static func updateWatch(_ box: IdentityBox, updated: Bool) -> AppUpdateWatch {
    let watch = AppUpdateWatch(
      executable: URL(fileURLWithPath: "/x/FXMacroscope"), identify: { _ in box.identity })
    if updated { replace(box, watch) }
    return watch
  }

  /// The app's file replaced, as an install does: the watch now reads updated.
  static func replace(_ box: IdentityBox, _ watch: AppUpdateWatch) {
    box.identity?.inode += 1
    watch.check()
  }

  /// Lays the window out until the banners' place and inset have gone through.
  static func settle(_ root: MainSplitViewController) {
    for _ in 0..<3 { root.view.layoutSubtreeIfNeeded() }
  }

  /// The update's banner spans from column 1's edge to the window's, under the title bar,
  /// as the toolbar does; never over Favourites. The list and the detail start below it.
  /// With Favourites hidden it starts at the window's edge; with the list hidden, at the
  /// detail's. It used to span the detail alone.
  @Test func theUpdateBannerSpansColumn1Onward() throws {
    let watch = Self.updateWatch(IdentityBox(), updated: true)
    let (window, root) = Self.window(model: model, manager: manager, updateWatch: watch)
    defer { window.close() }
    let split = root.splitView
    let columns = split.arrangedSubviews
    let titleBar = split.safeAreaInsets.top
    #expect(titleBar > 0)
    let banners = try #require(Self.banners(in: split))
    #expect(!banners.updated.isHidden, "the watch says updated")
    Self.settle(root)

    func inWindow(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
    let height = banners.updated.frame.height
    #expect(height > 0)
    let strip = inWindow(banners.updated)
    #expect(abs(strip.minX - inWindow(columns[1]).minX) < 0.5, "from column 1's edge: \(strip.minX)")
    #expect(strip.minX >= inWindow(columns[0]).maxX - 0.5, "never over Favourites")
    #expect(abs(strip.maxX - inWindow(split).maxX) < 0.5, "to the window's edge: \(strip.maxX)")
    #expect(abs(strip.maxY - (inWindow(split).maxY - titleBar)) < 0.5, "just under the title bar")
    // The column's content, not the column: a view's additional insets go to its subviews.
    for index in [1, 2] {
      let content = try #require(columns[index].subviews.first)
      #expect(
        abs(content.safeAreaInsets.top - (titleBar + height)) < 0.5,
        "column \(index) starts below it: \(content.safeAreaInsets.top)")
    }
    let list = try #require(Self.listScroll(in: columns[1]))
    #expect(
      abs(list.contentInsets.top - (titleBar + height)) < 0.5,
      "the list's rows start below it: \(list.contentInsets.top)")

    try #require(root.favouritesItem).isCollapsed = true
    Self.settle(root)
    #expect(abs(inWindow(banners.updated).minX - inWindow(split).minX) < 0.5, "Favourites hidden: from the window's edge")

    try #require(root.favouritesItem).isCollapsed = false
    try #require(root.navigationItem).isCollapsed = true
    Self.settle(root)
    #expect(
      abs(inWindow(banners.updated).minX - inWindow(columns[2]).minX) < 0.5, "the list hidden: from the detail's edge")
  }
}
