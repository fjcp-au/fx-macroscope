import AppKit
import Foundation
import MacsModel
import MacsShared
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The main window's AppKit toolbar follows the model (macs-3).
@MainActor
struct MainWindowToolbarTests {
  /// A model whose agent is a real protocol pane that never launches MICA.
  private func model() throws -> AppModel {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/toolbar-\(UUID())"))
    return model
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// arch/reviewer R1: the tracking started before the toolbar made its items must still
  /// see the arrangement, so a switch after the item appears reaches its icon.
  @Test func theArrangementItemFollowsASwitchWhenTrackingStartedBeforeIt() async throws {
    let model = try model()
    let panels = try #require(model.selectedPanels)
    let toolbar = MainWindowToolbar(model: model)
    toolbar.track()
    _ = toolbar.toolbar(
      NSToolbar(identifier: "test"), itemForItemIdentifier: MainWindowToolbar.arrangement,
      willBeInsertedIntoToolbar: true)
    #expect(toolbar.arrangementHelp == PanelArrangementButton.help(.columns))
    panels.setArrangement(.tabs)
    await settle()
    #expect(toolbar.arrangementHelp == PanelArrangementButton.help(.tabs))
  }

  /// The design: no sidebar toggle (⌥⌘S hides Favourites); Back and Forward, then the
  /// title, then the root's name and the filter just right of it (tour finding 55), the
  /// arrangement switch at the far right.
  @Test func theToolbarHoldsTheRootAndFilterAndNoSidebarToggle() throws {
    let toolbar = MainWindowToolbar(model: try model())
    let ids = toolbar.toolbarDefaultItemIdentifiers(NSToolbar(identifier: "test"))
    #expect(!ids.contains(.toggleSidebar))
    let history = try #require(ids.firstIndex(of: MainWindowToolbar.history))
    let title = try #require(ids.firstIndex(of: MainWindowToolbar.title))
    let bar = try #require(ids.firstIndex(of: MainWindowToolbar.listBar))
    #expect(history + 1 == title)
    #expect(title + 1 == bar)
    #expect(ids.last == MainWindowToolbar.arrangement)
  }

  /// Tour finding 55: the title item shows the window's title, in a label the title drag
  /// takes for the title.
  @Test func theTitleItemShowsTheWindowsTitle() throws {
    let model = try model()
    let toolbar = MainWindowToolbar(model: model)
    let titleItem = try item(MainWindowToolbar.title, of: toolbar)
    #expect(toolbar.shownTitle == model.windowTitle)
    let label = try #require(titleItem.view)
    #expect(TitleBarTitleDrag.holdsTitle(label, title: model.windowTitle))
    #expect(titleItem.visibilityPriority == .high)
  }

  private func item(_ id: NSToolbarItem.Identifier, of toolbar: MainWindowToolbar) throws -> NSToolbarItem {
    try #require(
      toolbar.toolbar(NSToolbar(identifier: "test"), itemForItemIdentifier: id, willBeInsertedIntoToolbar: true))
  }

  /// Review of macs-3: when the window is narrow the switch overflows first, and the
  /// root's name and filter stay in view.
  @Test func theSwitchOverflowsFirstAndTheFilterStays() throws {
    let toolbar = MainWindowToolbar(model: try model())
    #expect(try item(MainWindowToolbar.listBar, of: toolbar).visibilityPriority == .high)
    #expect(try item(MainWindowToolbar.arrangement, of: toolbar).visibilityPriority == .low)
  }

  /// 160821: Back and Forward are the system's own bordered buttons, in one group, so AppKit
  /// draws them on one surround. Not navigational (021403): AppKit would put them ahead of
  /// the tracking separator, over Favourites.
  @Test func backAndForwardAreOneGroupOfTheSystemsButtons() throws {
    let toolbar = MainWindowToolbar(model: try model())
    let history = try #require(try item(MainWindowToolbar.history, of: toolbar) as? NSToolbarItemGroup)
    #expect(!history.isNavigational)
    #expect(history.view == nil)
    let buttons = history.subitems
    #expect(buttons.map(\.itemIdentifier) == MainWindowToolbar.historyButtons.map(\.identifier))
    #expect(buttons.map(\.label) == ["Back", "Forward"])
    #expect(buttons.map(\.toolTip) == ["Back (⌘[)", "Forward (⌘])"])
    #expect(buttons.allSatisfy { $0.isBordered && $0.image != nil && $0.view == nil })
  }

  /// 160821: Back and Forward are enabled as the window's place history allows, and go back
  /// and forward in it.
  @Test func backAndForwardFollowThePlaceHistory() async throws {
    let model = try model()
    let toolbar = MainWindowToolbar(model: model)
    toolbar.track()
    _ = try item(MainWindowToolbar.history, of: toolbar)
    let back = try #require(toolbar.historyItem(MainWindowToolbar.back))
    let forward = try #require(toolbar.historyItem(MainWindowToolbar.forward))
    #expect(!back.isEnabled && !forward.isEnabled, "nowhere to go yet")
    model.within(toolbar.macroWindow) {
      model.selectProviders()
      model.recordPlace()
      model.selectLocation()
      model.recordPlace()
    }
    await settle()
    #expect(back.isEnabled)
    #expect(!forward.isEnabled)
    toolbar.goBack()
    await settle()
    #expect(model.within(toolbar.macroWindow) { model.currentPlace } == .providers)
    #expect(forward.isEnabled)
  }

  /// 160821: the title drag leaves the filter's clicks to it; the title is not among its
  /// controls, and Back and Forward and the arrangement switch, AppKit's buttons, have no
  /// view of their own.
  @Test func theTitleDragsControlsAreEveryItemsViewButTheTitle() throws {
    let toolbar = MainWindowToolbar(model: try model())
    _ = try item(MainWindowToolbar.history, of: toolbar)
    let title = try #require(try item(MainWindowToolbar.title, of: toolbar).view)
    let filter = try #require(try item(MainWindowToolbar.listBar, of: toolbar).view)
    _ = try item(MainWindowToolbar.arrangement, of: toolbar)
    let controls = toolbar.controlViews
    #expect(controls.contains { $0 === filter })
    #expect(!controls.contains { $0 === title })
    #expect(controls.count == 1)
  }

  /// Since macs-8 the filter is a segmented control, each segment's help naming its key;
  /// since 160821 it is AppKit's, sized by the system: no width of its own.
  @Test func theFilterNamesItsKeysAndSizesItself() throws {
    #expect(ListFilterControl.help(.selected) == "Selected (⌘0)")
    #expect(ListFilterControl.help(.active) == "Active (⌘2)")
    #expect(ListFilterControl.help(.all) == "All Agents (⌘3)")
    #expect(ListFilterControl.help(.allFiles) == "All Files (⌘4)")
    let toolbar = MainWindowToolbar(model: try model())
    let item = try item(MainWindowToolbar.listBar, of: toolbar)
    let control = try #require(toolbar.filterControl)
    #expect(item.isBordered)
    #expect(control.segmentCount == ListFilterControl.filters.count)
    #expect((0..<control.segmentCount).map { control.label(forSegment: $0) } == ListFilterControl.filters.map(\.title))
    #expect(ListFilterControl.filters.contains(.attention))
    #expect(ListFilterControl.help(.attention) == "Attention (⌘1)")
    #expect(control.toolTip(forSegment: 0) == "Selected (⌘0)")
    #expect(!control.constraints.contains { $0.firstAttribute == .width })
    #expect(control.intrinsicContentSize.width > 0)
  }

  /// 021404: AppKit sizes the item's glass platter to its view, so the view holds the
  /// control with `padding` either side, the control's height, and no width of its own.
  @Test func theFiltersViewGivesItsPlatterRoomAtEachEnd() throws {
    let toolbar = MainWindowToolbar(model: try model())
    let view = try #require(try item(MainWindowToolbar.listBar, of: toolbar).view)
    let control = try #require(toolbar.filterControl)
    #expect(view is ListFilterControl.Holder && control.superview === view)
    view.layoutSubtreeIfNeeded()
    let size = view.fittingSize
    let padding = ListFilterControl.padding
    #expect(padding >= 8)
    #expect(abs(size.width - (control.intrinsicContentSize.width + 2 * padding)) <= 1)
    #expect(size.height == ListFilterControl.height)
    view.setFrameSize(size)
    view.layoutSubtreeIfNeeded()
    #expect(control.frame.minX == padding)
    #expect(abs(view.bounds.maxX - control.frame.maxX - padding) <= 1)
  }

  /// 160821: the filter shows the window's choice, its chosen part in the standard blue
  /// (040516), and a segment chosen sets the window's filter.
  @Test func theFilterFollowsTheWindowAndSetsIt() async throws {
    let model = try model()
    let toolbar = MainWindowToolbar(model: model)
    toolbar.track()
    _ = try item(MainWindowToolbar.listBar, of: toolbar)
    let control = try #require(toolbar.filterControl)
    let window = toolbar.macroWindow
    #expect(ListFilterControl.filter(at: control.selectedSegment) == window.agentFilter)
    #expect(control.selectedSegmentBezelColor == StandardBlue.nsColor)
    let other = try #require(ListFilterControl.filters.first { $0 != window.agentFilter })
    control.selectedSegment = try #require(ListFilterControl.filters.firstIndex(of: other))
    toolbar.chooseFilterSegment(control)
    await settle()
    #expect((window.agentFilterWaiting ?? window.agentFilter) == other)
    #expect(ListFilterControl.filter(at: control.selectedSegment) == other)
    #expect(ListFilterControl.filter(at: 99) == nil)
  }
}
