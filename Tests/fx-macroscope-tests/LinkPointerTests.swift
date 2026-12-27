import Foundation
import MacsSharedSwiftUI
import MacsSharedCore
import SwiftUI
import Testing

@testable import fx_macroscope

/// The pointing hand over active links only (v1.139.0): which links count as active, how
/// a run's segments carry their URL, and that the recorder finds the link runs of a laid-out
/// text (and none in a text without links).
struct LinkPointerTests {
  @Test func anAnchorIsActiveOnlyWhenTheDocumentHasIt() {
    let anchors: Set<String> = ["install", "usage-1"]
    #expect(LinkActivity.isActive(URL(string: "#install")!, anchors: anchors))
    #expect(LinkActivity.isActive(URL(string: "#usage-1")!, anchors: anchors))
    #expect(!LinkActivity.isActive(URL(string: "#missing")!, anchors: anchors))
  }

  @Test func aPercentEncodedAnchorIsMatchedDecoded() {
    #expect(LinkActivity.isActive(URL(string: "#caf%C3%A9")!, anchors: ["café"]))
  }

  @Test func anythingButAnAnchorIsActive() {
    for link in ["https://example.com/a", "fx-macroscope-file:///tmp/x", "mailto:a@b.c"] {
      #expect(LinkActivity.isActive(URL(string: link)!, anchors: []))
    }
  }

  @Test @MainActor func eachRunKeepsItsOwnLinkInItsSegment() {
    let runs: [MarkdownBlock.Run] = [
      .init(text: "see "),
      .init(text: "the docs", linkDestination: "https://example.com/docs"),
      .init(text: " now", bold: true),
    ]
    let segments = TranscriptRunView.segments(runs, style: TranscriptStyle())
    #expect(segments.map { String($0.text.characters) } == ["see ", "the docs", " now"])
    #expect(segments.map(\.link) == [nil, URL(string: "https://example.com/docs"), nil])
  }

  /// The hover machinery (`LinkedTextWithHand`: continuous hover, pointer style, a second text
  /// layout) is chosen by this predicate alone, so a block it refuses is the bare `Text`.
  @Test func aBlockWithoutALinkHasNoHand() {
    let plain: [(text: AttributedString, link: URL?)] = [
      (AttributedString("just "), nil), (AttributedString("words"), nil),
    ]
    #expect(!LinkedText.hasActiveLink(plain, isActive: .all))
    #expect(!LinkedText.hasActiveLink([], isActive: .all))
  }

  @Test func aBlockWithAnActiveLinkHasTheHand() {
    let web = URL(string: "https://example.com")!
    let linked: [(text: AttributedString, link: URL?)] = [
      (AttributedString("see "), nil), (AttributedString("this"), web),
    ]
    #expect(LinkedText.hasActiveLink(linked, isActive: .all))
  }

  @Test func aDeadAnchorLinkGetsTheBareTextToo() {
    let anchor = URL(string: "#missing")!
    let blocks: [(text: AttributedString, link: URL?)] = [(AttributedString("jump"), anchor)]
    #expect(!LinkedText.hasActiveLink(blocks, isActive: LinkPredicate(anchors: ["install"])))
    #expect(LinkedText.hasActiveLink(blocks, isActive: LinkPredicate(anchors: ["missing"])))
    #expect(LinkedText.hasActiveLink(blocks, isActive: .all))
  }

  @Test @MainActor func theBareTextRenders() {
    let web = URL(string: "https://example.com")!
    let segments: [(text: AttributedString, link: URL?)] = [
      (AttributedString("a "), nil), (AttributedString("b"), web),
    ]
    let renderer = ImageRenderer(content: LinkedText.visible(segments).frame(width: 200, height: 30))
    #expect(renderer.cgImage != nil)
  }

  @Test @MainActor func theRecorderFindsTheMarkedRunAndOnlyIt() {
    let rects = LinkRects()
    let link = URL(string: "https://example.com")!
    let marked = Text("plain \(Text("linked").customAttribute(ActiveLinkMark(url: link))) plain")
      .textRenderer(LinkRecorder(rects: rects))
      .frame(width: 400, height: 40)
    let renderer = ImageRenderer(content: marked)
    _ = renderer.cgImage
    #expect(rects.all.count == 1)
    let run = rects.all[0].rect
    #expect(rects.link(at: CGPoint(x: run.midX, y: run.midY)) == link)
    #expect(rects.link(at: CGPoint(x: -5, y: -5)) == nil)
  }

  @Test @MainActor func aTextWithoutLinksRecordsNothing() {
    let rects = LinkRects()
    rects.set([(CGRect(x: 0, y: 0, width: 10, height: 10), URL(string: "https://example.com")!)])
    let unmarked = Text("nothing to click").textRenderer(LinkRecorder(rects: rects))
      .frame(width: 400, height: 40)
    _ = ImageRenderer(content: unmarked).cgImage
    #expect(rects.all.isEmpty)
  }
}
