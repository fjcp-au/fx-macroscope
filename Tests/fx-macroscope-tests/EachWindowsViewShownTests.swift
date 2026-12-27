import AppKit
import Foundation
import MacsTerminal
import Testing

@testable import fx_macroscope

/// Each window's view of one transcript has its own shown state (macs-17, review F1 and
/// F2): a deck or column that hides or lets go of its view says so, and a view out of
/// sight in one window never counts as shown because another window shows the agent. So
/// a hidden view does no work, and never takes the shell's terminal view from where its
/// window shows it (`ShellTerminalHost.takes`).
@MainActor
struct EachWindowsViewShownTests {
  let one = UUID()
  let two = UUID()

  /// A pane that draws in many windows: the app shows an agent in one window at a time
  /// (085219), so these tests turn the many-window machinery on (211250).
  private func pane() -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.drawsInManyWindows = true
    return pane
  }

  @Test func eachWindowGetsItsOwnViewOfATranscript() {
    let pane = pane()
    #expect(pane.view(in: one) === pane.view(in: one))
    #expect(pane.view(in: one) !== pane.view(in: two))
  }

  /// F1: window two selects the agent, then something else; it says so.
  @Test func aDeckThatStopsShowingATranscriptSaysSo() {
    let (pane, other) = (pane(), pane())
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowID: one)
    deckTwo.show(pane, among: [pane, other], windowID: two)
    let (viewOne, viewTwo) = (pane.view(in: one), pane.view(in: two))
    #expect(pane.visibility.isShown(viewOne))
    #expect(pane.visibility.isShown(viewTwo))

    deckTwo.show(other, among: [other], windowID: two)
    #expect(!pane.visibility.isShown(viewTwo), "window two let it go")
    #expect(pane.visibility.isShown(viewOne), "window one still shows it")
    #expect(pane.visibility.isShown)

    deckOne.show(nil, among: [], windowID: one)
    #expect(!pane.visibility.isShown(viewOne))
    #expect(!pane.visibility.isShown, "no window shows it: the pane is hidden")
    #expect(pane.transcript.maxEntries == PaneRowCap.hidden)
  }

  /// A deck that hides its view (another agent selected, the pane kept) says so too.
  @Test func aDeckThatHidesItsViewLeavesTheOtherWindowsShown() {
    let (pane, other) = (pane(), pane())
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowID: one)
    deckTwo.show(other, among: [pane, other], windowID: two)
    #expect(!pane.visibility.isShown(pane.view(in: two)))
    #expect(pane.visibility.isShown(pane.view(in: one)))
  }

  @Test func aDismantledDeckShowsNothing() {
    let pane = pane()
    let deck = PaneDeck()
    deck.show(pane, among: [pane], windowID: two)
    deck.letGo()
    #expect(!pane.visibility.isShown(pane.view(in: two)))
  }

  @Test func aColumnThatLetsItsViewGoSaysSo() {
    let pane = pane()
    let column = ColumnPaneContainer()
    column.adopt(pane, shown: true, windowID: one)
    #expect(pane.visibility.isShown(pane.view(in: one)))
    column.release()
    #expect(!pane.visibility.isShown(pane.view(in: one)))
  }

  /// A move from the deck into a column of the same window: one view, two holders; the
  /// deck letting go doesn't hide what the column shows, in either order.
  @Test func theDeckLettingGoLeavesTheColumnsViewShown() {
    let pane = pane()
    let (deck, column) = (PaneDeck(), ColumnPaneContainer())
    deck.show(pane, among: [pane], windowID: one)
    column.adopt(pane, shown: true, windowID: one)
    deck.show(nil, among: [], windowID: one)
    #expect(pane.visibility.isShown(pane.view(in: one)))

    let back = PaneDeck()
    column.release()
    back.show(pane, among: [pane], windowID: one)
    #expect(pane.visibility.isShown(pane.view(in: one)))
  }

  @Test func aClosedWindowsViewIsShownNoMore() {
    let pane = pane()
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowID: one)
    deckTwo.show(pane, among: [pane], windowID: two)
    let viewTwo = pane.view(in: two)
    pane.dropView(in: two)
    #expect(!pane.visibility.isShown(viewTwo))
    #expect(pane.visibility.isShown(pane.view(in: one)))
  }

  /// The first window, which has the pane's own view, closes: the second keeps its view,
  /// still shown, and the pane stays shown.
  @Test func closingTheHostWindowLeavesTheOtherWindowsViewShown() {
    let pane = pane()
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowID: one)
    deckTwo.show(pane, among: [pane], windowID: two)
    let (viewOne, viewTwo) = (pane.view(in: one), pane.view(in: two))
    pane.dropView(in: one)
    #expect(pane.view(in: two) === viewTwo, "window two keeps its own view")
    #expect(pane.visibility.isShown(viewTwo))
    #expect(!pane.visibility.isShown(viewOne))
    #expect(pane.visibility.isShown)
  }

  /// F2: an agent's pane, as the app makes it: the second window's view, once its deck
  /// lets the agent go, isn't shown, so its shell island never takes the terminal.
  @Test func aFolderPanesViewInTheOtherWindowIsHiddenWhenItsDeckLetsGo() throws {
    _ = NSApplication.shared
    let pane = ProtocolPane { FolderPaneView(pane: $0) }
    pane.drawsInManyWindows = true
    let other = ProtocolPane()
    let (deckOne, deckTwo) = (PaneDeck(), PaneDeck())
    deckOne.show(pane, among: [pane], windowID: one)
    deckTwo.show(pane, among: [pane, other], windowID: two)
    let viewOne = try #require(pane.view(in: one) as? FolderPaneView)
    let viewTwo = try #require(pane.view(in: two) as? FolderPaneView)
    #expect(viewOne.isShown)
    #expect(viewTwo.isShown)

    deckTwo.show(other, among: [pane, other], windowID: two)
    #expect(!viewTwo.isShown, "window two shows another agent")
    #expect(viewOne.isShown, "window one still shows this one")
    #expect(ShellTerminalHost.takes(shown: viewTwo.isShown, held: true, holderShowing: true) == false)
  }

  @Test func deckKeepsTheShownPaneAndFiveRecentOnesAttached() {
    _ = NSApplication.shared
    let id = UUID()
    let panes = (0..<12).map { _ in ProtocolPane() }
    let deck = PaneDeck()
    for pane in panes { deck.show(pane, among: panes, windowID: id) }
    #expect(deck.subviews.count == 1 + PaneDeck.keptHidden)

    let first = panes[0]
    let view = first.view(in: id)
    #expect(view.superview == nil)
    deck.show(first, among: panes, windowID: id)
    #expect(first.view(in: id) === view, "a detached pane keeps its view")
    #expect(view.superview === deck)
    #expect(!view.isHidden)
    #expect(deck.subviews.count == 1 + PaneDeck.keptHidden)

    let rest = Array(panes.dropFirst())
    deck.show(rest[0], among: rest, windowID: id)
    #expect(!deck.recent.contains(ObjectIdentifier(first)), "a removed pane leaves the list")
  }
}
