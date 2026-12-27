import AppKit
import Foundation
import MacsTerminal
import Observation
import Testing

@testable import fx_macroscope

/// One agent open in two windows (fx-agents-arch backlog 002410): each window's view of the
/// conversation keeps its own window's panels. When the panels were the pane's, each
/// window's deck handed the pane its own on every update, which told the other window's
/// deck (SwiftUI observes what `updateNSView` reads) to update and hand its own back: the
/// two windows redrew without end, and each drew with the other's panels, so both flickered
/// between the transcript and nothing.
@MainActor
struct TwoWindowsOneAgentTests {
  let one = UUID()
  let two = UUID()

  /// Set by an observation's `onChange`, which may run off the main actor's isolation.
  final class Flag: @unchecked Sendable {
    var isSet = false
  }

  private func folderPane() -> ProtocolPane {
    _ = NSApplication.shared
    let pane = ProtocolPane { FolderPaneView(pane: $0) }
    pane.drawsInManyWindows = true  // the app draws in one window at a time (085219); 211250
    return pane
  }

  /// What SwiftUI does for each window's deck: it observes what the deck's update reads.
  /// The other window's deck updating again, steady, must not invalidate it.
  @Test func oneWindowsDeckUpdatingLeavesTheOtherWindowsDeckAlone() {
    let pane = folderPane()
    let (panelsOne, panelsTwo) = (WindowPanels(), WindowPanels())
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)

    let invalidated = Flag()
    withObservationTracking {
      deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    } onChange: {
      invalidated.isSet = true
    }
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)
    #expect(!invalidated.isSet, "window two's update made window one's deck update again")
  }

  /// Each window's view keeps its own window's panels, but the agent has one layout
  /// (153923): both windows draw it, and a change of arrangement shows in both.
  @Test func bothWindowsViewsDrawTheAgentsOneLayout() async throws {
    let pane = folderPane()
    let key = AgentLayoutKey(microspace: "/Users/x/proj", stamp: "2026-12-05-082500+0800")
    pane.layoutKey = { [key] in key }
    let (panelsOne, panelsTwo) = (WindowPanels(), WindowPanels())
    let book = LayoutBook()
    book.set(.tabs, for: key)
    panelsOne.layouts = book
    panelsTwo.layouts = book
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)
    deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)
    // The views apply what they observe a main-queue turn later.
    try await Task.sleep(for: .milliseconds(100))

    let viewOne = try #require(pane.view(in: one) as? FolderPaneView)
    let viewTwo = try #require(pane.view(in: two) as? FolderPaneView)
    #expect(viewOne.windowPanels === panelsOne)
    #expect(viewTwo.windowPanels === panelsTwo)
    // The Tabs bar is the row's to draw (153923), not the pane's: each window's panels say
    // which arrangement its view draws.
    #expect(AgentPanels.folder(pane, window: panelsOne).arrangement == .tabs, "window one shows Tabs")
    #expect(AgentPanels.folder(pane, window: panelsTwo).arrangement == .tabs, "window two shows Tabs")

    book.set(.columns, for: key)
    deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)
    try await Task.sleep(for: .milliseconds(100))
    #expect(AgentPanels.folder(pane, window: panelsOne).arrangement == .columns)
    #expect(AgentPanels.folder(pane, window: panelsTwo).arrangement == .columns)
    #expect(viewOne.headerView != nil, "window one shows Columns")
    #expect(viewTwo.headerView != nil, "window two shows Columns")
  }

  /// The first window closes: its panels go, and the second window's view keeps its own.
  @Test func closingTheFirstWindowDropsItsPanels() throws {
    let pane = folderPane()
    let (panelsOne, panelsTwo) = (WindowPanels(), WindowPanels())
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowPanels: panelsOne, windowID: one)
    deckTwo.show(pane, among: [pane], windowPanels: panelsTwo, windowID: two)
    #expect(pane.windowPanels === panelsOne)

    pane.dropView(in: one)
    #expect(pane.windowPanels == nil)
    let viewTwo = try #require(pane.view(in: two) as? FolderPaneView)
    #expect(viewTwo.windowPanels === panelsTwo)
  }
}
