import AppKit
import SwiftUI
import Testing

@testable import fx_macroscope

/// The deck's layout: it answers its own size, its panes publish none into the window's
/// constraint engine, and a pane knows when the deck hides it.
@MainActor
struct OutsideDeckLayoutTests {
  @Test func theDeckTakesWhatItIsOffered() {
    let offered = PaneDeckView.size(for: ProposedViewSize(width: 640, height: 480))
    #expect(offered == CGSize(width: 640, height: 480))
    #expect(PaneDeckView.size(for: .unspecified) == .zero)
    #expect(PaneDeckView.size(for: ProposedViewSize(width: 300, height: nil)) == CGSize(width: 300, height: 0))
  }

  @Test func theDeckHasNoIntrinsicSize() {
    let size = PaneDeck().intrinsicContentSize
    #expect(size.width == NSView.noIntrinsicMetric)
    #expect(size.height == NSView.noIntrinsicMetric)
  }

  @Test func aTranscriptPaneIsAPlainAppKitViewWithNoSize() throws {
    let pane = PaneFactory.transcriptPane()
    let deckView = try #require(pane.view as? FolderPaneView)
    #expect(deckView.intrinsicContentSize.height == NSView.noIntrinsicMetric)
  }

  @Test func aPaneKnowsWhenTheDeckHidesIt() {
    let first = ProtocolPane(activityInterval: 3600)
    let second = ProtocolPane(activityInterval: 3600)
    #expect(first.visibility.isShown, "shown until the deck says otherwise")
    let deck = PaneDeck()
    deck.show(first, among: [first, second])
    #expect(first.visibility.isShown)
    #expect(!second.visibility.isShown)
    deck.show(second, among: [first, second])
    #expect(!first.visibility.isShown)
    #expect(second.visibility.isShown)
    deck.show(nil, among: [first, second])
    #expect(!first.visibility.isShown)
    #expect(!second.visibility.isShown)
  }

  @Test func theDecksRootViewTellsItsContentWhetherItIsShown() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let deckView = FolderPaneView(pane: pane)
    #expect(deckView.isShown)
    pane.setVisible(false)
    #expect(!deckView.isShown)
    pane.setVisible(true)
    #expect(deckView.isShown)
    deckView.tearDown()
  }
}
