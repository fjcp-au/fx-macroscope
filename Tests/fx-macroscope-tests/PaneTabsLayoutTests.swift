import AppKit
import MacroHarness
import SwiftUI
import Testing

@testable import fx_macroscope

/// The AppKit agent pane laid out in the deck, in Tabs and in Columns: the top bar, the
/// conversation below it and an approval's bar, each at its full size (item 104658: in
/// Tabs the pane showed one tiny tab, no transcript and an empty approval card).
@MainActor
@Suite("Pane tabs layout")
struct PaneTabsLayoutTests {
  private let size = NSSize(width: 800, height: 600)

  /// A pane with an approval waiting, in `arrangement`, shown in a deck `size` big; the
  /// deck is laid out first at no size, as a new window's is, then at `size`.
  private func laidOut(_ arrangement: PanelArrangement) throws -> (ProtocolPane, FolderPaneView) {
    let pane = PaneFactory.transcriptPane()
    pane.panelTitle = { "arch/macrolead" }
    pane.panelFront.unsavedArrangement = arrangement
    pane.transcript.apply(
      .message(.approve(command: "ls -la", detail: "list", ask: "1", readPassHost: nil)))
    let deck = PaneDeck(frame: .zero)
    deck.show(pane, among: [pane])
    deck.layoutSubtreeIfNeeded()
    deck.setFrameSize(size)
    deck.layoutSubtreeIfNeeded()
    let view = try #require(pane.view as? FolderPaneView)
    return (pane, view)
  }

  @Test(arguments: [PanelArrangement.tabs, .columns])
  func theConversationAndTheApprovalFillThePane(_ arrangement: PanelArrangement) throws {
    let (pane, view) = try laidOut(arrangement)
    #expect(view.frame.size == size, "the deck's pane fills it")
    let body = view.conversationView
    #expect(!body.isHidden)
    // In Tabs the row draws the bar above the pane (153923); in Columns the pane's own
    // header sits on top.
    let top = arrangement == .tabs ? 0 : ColumnHeaderLook.height + 1
    #expect(body.frame == NSRect(x: 0, y: top, width: size.width, height: size.height - top))
    let bar = body.barView
    #expect(bar.frame.width == size.width, "the approval's bar is the pane's width")
    #expect(bar.frame.height > 0)
    #expect(bar.frame.maxY == body.bounds.height, "at the bottom")
    #expect(body.transcriptView.frame.width == size.width)
    #expect(body.transcriptView.frame.height > 0, "the transcript above it")
    if case .approve = pane.transcript.gate {} else { Issue.record("the approval is waiting") }
    view.tearDown()
  }

  /// The Tabs bar as the row draws it (153923), the pane's width, holding the conversation's
  /// tab alone: the pane itself draws no bar now.
  private func tabsBar() -> PanelTabStrip {
    let tabs = [Self.model("arch/macrolead", front: true)]
    let strip = PanelTabStrip(tabs: { tabs })
    strip.frame = NSRect(x: 0, y: 0, width: size.width, height: ColumnHeaderLook.height)
    strip.show(tabs)
    strip.layoutSubtreeIfNeeded()
    return strip
  }

  /// A lone tab spans the track (the Finder tabs design, step 2), its name centred in it,
  /// whole, in the regular weight and bright.
  @Test func tabsShowALoneTabAcrossTheTrack() throws {
    let strip = tabsBar()
    #expect(strip.frame == NSRect(x: 0, y: 0, width: size.width, height: ColumnHeaderLook.height))
    let tabs = strip.tabViews
    #expect(tabs.count == 1, "the conversation's tab alone")
    let tab = try #require(tabs.first)
    #expect(tab.frame == strip.geometry.track)
    let title = tab.titleView
    #expect(title.frame.width >= title.intrinsicContentSize.width, "the name is not cut short")
    #expect(title.frame.width > 40)
    #expect(abs(title.frame.midX - tab.bounds.midX) <= 1, "the name is centred")
    #expect(!Self.isBold(title))
    #expect(title.textColor == .labelColor, "in front, bright")
    strip.tearDown()
  }

  /// Two tabs share the track equally; the one behind is dim, neither bold.
  @Test func twoTabsHaveEqualWidths() throws {
    let strip = tabsBar()
    strip.show([Self.model("arch/macrolead", front: true), Self.model("notes.md", front: false)])
    strip.layoutSubtreeIfNeeded()
    let tabs = strip.tabViews
    #expect(tabs.count == 2)
    #expect(tabs.map { $0.frame.width } == [392, 392], "half of the 784-point track each")
    #expect(tabs.map { $0.frame.minX } == [8, 400])
    #expect(tabs.map { $0.titleView.textColor } == [.labelColor, .secondaryLabelColor])
    #expect(!tabs.contains { Self.isBold($0.titleView) })
    strip.tearDown()
  }

  /// A tab too narrow for its group drops its progress before its icon or its name.
  @Test func aNarrowTabDropsItsProgressFirst() throws {
    let strip = tabsBar()
    var tab = Self.model("arch/macrolead", front: true)
    tab.symbol = "terminal"
    tab.progress = HarnessAgentProgress(done: 1, total: 3, label: "steps")
    strip.show([tab])
    strip.layoutSubtreeIfNeeded()
    let view0 = try #require(strip.tabViews.first)
    #expect(!view0.progressView.isHidden && !view0.iconView.isHidden, "room for all three")
    let title = PanelTabView.naturalSize(view0.titleView).width
    let icon = view0.iconView.intrinsicContentSize.width
    // Room for the icon and the name, not the progress: the track less the group's margins.
    let insets = 2 * TabBarLook.sideInset + 2 * (2 * TabBarLook.contentGap)
    let room = title + icon + TabGroupLayout.gap + insets + 10
    strip.setFrameSize(NSSize(width: room, height: ColumnHeaderLook.height))
    strip.layoutSubtreeIfNeeded()
    #expect(view0.progressView.isHidden, "the progress goes first")
    #expect(!view0.iconView.isHidden, "the icon stays")
    #expect(view0.titleView.frame.width == title, "the name whole")
    strip.tearDown()
  }

  /// 044916: wide tabs show a long file name whole, with their ✕ and pop-out's room kept;
  /// the name is cut only when the tab runs out of room.
  @Test func aWideTabShowsALongNameWhole() throws {
    let strip = tabsBar()
    let names = [
      "2026-12-06-agent-file-view-beside-transcript-design.md",
      "2026-12-06-quit-and-close-when-turns-end-design.md",
    ]
    strip.show(
      names.enumerated().map { index, name in
        var tab = Self.model(name, front: index == 0)
        tab.symbol = "doc.text"
        tab.close = {}
        tab.popOut = {}
        return tab
      })
    strip.setFrameSize(NSSize(width: 1400, height: ColumnHeaderLook.height))
    strip.layoutSubtreeIfNeeded()
    for tab in strip.tabViews {
      let title = tab.titleView
      let text = title.attributedStringValue.size().width
      #expect(tab.frame.width > text + 100, "the tab has room to spare")
      #expect(title.frame.width >= text, "\(title.stringValue) is whole, not cut short")
      // The cell's padding counts too: a frame as wide as the bare text still truncates.
      let cell = try #require(title.cell)
      #expect(title.frame.width >= cell.cellSize.width, "\(title.stringValue) fits its cell")
      #expect(!tab.iconView.isHidden)
    }
    // Too narrow for the name: it is cut, and stays clear of the buttons' room.
    strip.setFrameSize(NSSize(width: 300, height: ColumnHeaderLook.height))
    strip.layoutSubtreeIfNeeded()
    for tab in strip.tabViews {
      let title = tab.titleView
      #expect(title.frame.width < title.attributedStringValue.size().width, "cut when out of room")
      #expect(title.frame.minX >= TabBarGeometry.buttonMargin - 1)
      #expect(title.frame.maxX <= tab.bounds.maxX - TabBarGeometry.buttonMargin + 1)
    }
    strip.tearDown()
  }

  /// The strip draws its bar from the geometry (the Finder tabs design, step 3): the front
  /// tab's lozenge is lighter than the tab behind it.
  @Test func theStripDrawsTheFrontTabLighter() throws {
    let strip = tabsBar()
    strip.show([Self.model("arch/macrolead", front: true), Self.model("notes.md", front: false)])
    strip.layoutSubtreeIfNeeded()
    let size = strip.bounds.size
    let rep = try TabBarPainterTests.render(size) { strip.draw(strip.bounds) }
    let mid = size.height / 2
    let front = TabBarPainterTests.brightness(rep, at: CGPoint(x: 20, y: mid))
    let behind = TabBarPainterTests.brightness(rep, at: CGPoint(x: size.width - 20, y: mid))
    #expect(front > behind + 0.05, "front \(front), behind \(behind)")
    strip.tearDown()
  }

  /// A row column's tab: a ✕ and a pop-out.
  private static func slot(_ title: String) -> PanelTabView.Model {
    var tab = model(title, front: false)
    tab.close = {}
    tab.popOut = {}
    return tab
  }

  private static func hover(_ tab: PanelTabView, _ on: Bool) throws {
    let event = try #require(
      NSEvent.enterExitEvent(
        with: on ? .mouseEntered : .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    if on { tab.mouseEntered(with: event) } else { tab.mouseExited(with: event) }
  }

  /// A tab's ✕ and pop-out are hidden until the pointer is over it, then pinned at its
  /// edges (the Finder tabs design, step 4); the strip fills the tab under the pointer.
  @Test func aTabsButtonsShowOnHoverAtItsEdges() throws {
    let strip = tabsBar()
    strip.show([Self.model("arch/macrolead", front: true), Self.slot("worker")])
    strip.layoutSubtreeIfNeeded()
    let tab = try #require(strip.tabViews.last)
    #expect(tab.closeView.isHidden && tab.popOutView.isHidden, "hidden off hover")
    #expect(strip.geometry.hoverFill == nil)
    try Self.hover(tab, true)
    strip.layoutSubtreeIfNeeded()
    #expect(!tab.closeView.isHidden && !tab.popOutView.isHidden, "shown on hover")
    #expect(tab.closeView.frame.minX == TabBarLook.buttonInset, "the ✕ at the left edge")
    #expect(tab.popOutView.frame.maxX == tab.bounds.width - TabBarLook.buttonInset, "the pop-out at the right")
    #expect(strip.geometry.hoverFill != nil, "the strip fills the hovered tab")
    try Self.hover(tab, false)
    #expect(tab.closeView.isHidden && tab.popOutView.isHidden, "hidden again")
    strip.tearDown()
  }

  /// A hover shows the buttons in room the group already kept: the name never moves.
  @Test func theNameStaysPutOnAHover() throws {
    let strip = tabsBar()
    strip.show([Self.model("arch/macrolead", front: true), Self.slot("worker")])
    strip.layoutSubtreeIfNeeded()
    let tab = try #require(strip.tabViews.last)
    let before = tab.titleView.frame
    try Self.hover(tab, true)
    strip.layoutSubtreeIfNeeded()
    tab.layoutSubtreeIfNeeded()
    #expect(tab.titleView.frame == before)
    #expect(!tab.titleView.frame.intersects(tab.closeView.frame), "clear of the ✕")
    #expect(!tab.titleView.frame.intersects(tab.popOutView.frame), "clear of the pop-out")
    strip.tearDown()
  }

  /// As Finder's: the bar is a tab group, each tab a radio button, the front one selected.
  @Test func theBarIsATabGroupOfRadioButtons() throws {
    let strip = tabsBar()
    strip.show([Self.model("arch/macrolead", front: true), Self.slot("worker")])
    #expect(strip.accessibilityRole() == .tabGroup)
    #expect(strip.isAccessibilityElement())
    #expect((strip.accessibilityTabs() as? [PanelTabView]) == strip.tabViews)
    let tabs = strip.tabViews
    #expect(tabs.map { $0.accessibilityRole() } == [.radioButton, .radioButton])
    #expect(tabs.map { $0.isAccessibilitySelected() } == [true, false])
    #expect(tabs.map { $0.accessibilityValue() as? Int } == [1, 0])
    var worker = Self.slot("worker")
    worker.isSelected = true
    strip.show([Self.model("arch/macrolead", front: false), worker])
    #expect(tabs.map { $0.isAccessibilitySelected() } == [false, true], "follows the front")
    strip.tearDown()
  }

  private static func model(_ title: String, front: Bool) -> PanelTabView.Model {
    PanelTabView.Model(
      title: title, symbol: nil, isSelected: front, help: title, accessibility: title,
      progress: nil, popOut: nil, close: nil, select: {})
  }

  private static func isBold(_ label: NSTextField) -> Bool {
    label.font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
  }

  /// A narrow pane keeps its size (item 104658); a bar too narrow for its tabs clips them.
  @Test func aNarrowStripKeepsThePanesSize() throws {
    let (_, view) = try laidOut(.tabs)
    view.superview?.setFrameSize(NSSize(width: 60, height: size.height))
    view.superview?.layoutSubtreeIfNeeded()
    #expect(view.frame.size == NSSize(width: 60, height: size.height))
    #expect(view.conversationView.frame.width == 60)
    view.tearDown()
    let strip = tabsBar()
    strip.setFrameSize(NSSize(width: 60, height: ColumnHeaderLook.height))
    strip.layoutSubtreeIfNeeded()
    #expect(strip.clipsToBounds)
    #expect((strip.tabViews.first?.frame.maxX ?? 0) <= 60, "cut at the track's end")
    strip.tearDown()
  }

  /// The strip and the body paint only inside their bounds (item 104658): the strip's
  /// opaque fill of a dirty rect past its bounds covered the pane, leaving one tiny tab.
  @Test func theStripAndTheBodyPaintOnlyTheirBounds() throws {
    let (_, view) = try laidOut(.tabs)
    let strip = tabsBar()
    defer { strip.tearDown() }
    let body = view.conversationView
    for painted in [strip, body] as [NSView] {
      #expect(painted.clipsToBounds, "\(type(of: painted)) clips")
      let side = 1200
      let rep = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      painted.draw(NSRect(x: 0, y: 0, width: side, height: side))
      NSGraphicsContext.restoreGraphicsState()
      // Inside its bounds it is painted; well past them, nothing.
      #expect((rep.colorAt(x: 2, y: side - 2)?.alphaComponent ?? 0) > 0, "\(type(of: painted)) paints itself")
      #expect((rep.colorAt(x: side - 2, y: 2)?.alphaComponent ?? 1) == 0, "\(type(of: painted)) paints past its bounds")
    }
    view.tearDown()
  }

  /// SwiftUI's Tabs bar (a file agent's pane) is the header's height, not half the window
  /// (item 104659).
  @Test func swiftUIsTabsBarIsTheHeadersHeight() throws {
    #expect(
      PanelTabBar.size(for: ProposedViewSize(width: 800, height: 600))
        == CGSize(width: 800, height: ColumnHeaderLook.height))
    let pane = ProtocolPane(activityInterval: 3600)
    pane.panelTitle = { "notes.md" }
    let host = NSHostingView(
      rootView: VStack(spacing: 0) {
        PanelTabBar(panels: AgentPanels.folder(pane, window: nil))
        Color.clear
      })
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    let strip = try #require(Self.first(PanelTabStrip.self, in: host))
    #expect(strip.frame.height == ColumnHeaderLook.height)
    #expect(strip.frame.width == size.width)
  }

  private static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let view = view as? T { return view }
    for subview in view.subviews {
      if let found = first(type, in: subview) { return found }
    }
    return nil
  }
}
