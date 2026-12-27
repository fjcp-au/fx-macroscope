import AppKit
import Foundation
import MacsShared
import Testing

@testable import fx_macroscope

/// View › Wrap Lines: which panel it acts on, and each panel's choice, kept by its agent.
@MainActor
@Suite("Line wrap")
struct LineWrapTests {
  let defaults = UserDefaults(suiteName: "line-wrap-tests-\(UUID())")!
  let key = AgentLayoutKey(microspace: "/a/b", stamp: "2026-11-23-123612+1100")
  let other = AgentLayoutKey(microspace: "/a/b", stamp: "2026-11-23-123613+1100")

  @Test func theRenderedTranscriptStartsWrappedAndTheOthersUnwrapped() {
    let store = LineWrapStore(defaults: defaults)
    #expect(store.wraps(.transcriptRendered, for: key))
    #expect(!store.wraps(.transcriptText, for: key))
    #expect(!store.wraps(.editor, for: key))
  }

  @Test func theRenderedTranscriptKeepsItsChoiceAcrossARelaunch() {
    let store = LineWrapStore(defaults: defaults)
    store.set(false, .transcriptRendered, for: key)
    #expect(!store.wraps(.transcriptRendered, for: key))
    #expect(store.wraps(.transcriptRendered, for: other), "another agent's")
    #expect(!store.wraps(.transcriptText, for: key), "the Text view is another panel")
    #expect(!LineWrapStore(defaults: defaults).wraps(.transcriptRendered, for: key), "in the settings")
    store.set(true, .transcriptRendered, for: key)
    #expect(LineWrapStore(defaults: defaults).wraps(.transcriptRendered, for: key), "back to the default")
  }

  @Test func eachPanelOfEachAgentKeepsItsOwnChoiceAcrossARelaunch() {
    let store = LineWrapStore(defaults: defaults)
    store.set(true, .transcriptText, for: key)
    #expect(store.wraps(.transcriptText, for: key))
    #expect(!store.wraps(.editor, for: key), "the editor is another panel")
    #expect(!store.wraps(.transcriptText, for: other), "another agent's")
    let relaunched = LineWrapStore(defaults: defaults)
    #expect(relaunched.wraps(.transcriptText, for: key), "in the settings")
    relaunched.set(false, .transcriptText, for: key)
    #expect(!LineWrapStore(defaults: defaults).wraps(.transcriptText, for: key))
  }

  @Test func onlyTheNewestWrappingPanelsAreKept() {
    var clock = Date(timeIntervalSince1970: 0)
    let store = LineWrapStore(defaults: defaults, limit: 2, now: { clock })
    for (index, stamp) in ["2026-11-23-000001+1100", "2026-11-23-000002+1100", "2026-11-23-000003+1100"]
      .enumerated()
    {
      clock = Date(timeIntervalSince1970: Double(index))
      store.set(true, .editor, for: AgentLayoutKey(microspace: "/m", stamp: stamp))
    }
    let reread = LineWrapStore(defaults: defaults)
    #expect(!reread.wraps(.editor, for: AgentLayoutKey(microspace: "/m", stamp: "2026-11-23-000001+1100")))
    #expect(reread.wraps(.editor, for: AgentLayoutKey(microspace: "/m", stamp: "2026-11-23-000003+1100")))
  }

  @Test func aChoiceWithNoKeyYetIsKeptInMemory() {
    let store = LineWrapStore(defaults: defaults)
    let choice = LineWrapChoice(.transcriptText, store: store)
    #expect(!choice.wraps(key: nil))
    choice.set(true, key: nil)
    #expect(choice.wraps(key: nil))
    #expect(!choice.wraps(key: key), "the settings have none for the agent")
    choice.set(true, key: key)
    #expect(choice.wraps(key: key))
    #expect(LineWrapStore(defaults: defaults).wraps(.transcriptText, for: key))
  }

  @Test func theItemActsOnThePanelOnScreenWithTheChoice() {
    #expect(LineWrapPanel.choose(transcriptShown: false, editorShown: false, transcriptFocused: false) == nil)
    #expect(LineWrapPanel.choose(transcriptShown: true, editorShown: false, transcriptFocused: false) == .transcriptText)
    #expect(LineWrapPanel.choose(transcriptShown: false, editorShown: true, transcriptFocused: true) == .editor)
    // Both on screen: the Text view while it has the keyboard, else the file's editor.
    #expect(LineWrapPanel.choose(transcriptShown: true, editorShown: true, transcriptFocused: true) == .transcriptText)
    #expect(LineWrapPanel.choose(transcriptShown: true, editorShown: true, transcriptFocused: false) == .editor)
    // The rendered transcript is a panel of its own.
    #expect(
      LineWrapPanel.choose(transcriptShown: true, editorShown: false, transcriptFocused: false, rendered: true)
        == .transcriptRendered)
    #expect(
      LineWrapPanel.choose(transcriptShown: true, editorShown: true, transcriptFocused: true, rendered: true)
        == .transcriptRendered)
  }

  // MARK: The rendered transcript's layout

  /// An answer with a long code line, a long paragraph and a wide table.
  static let longAnswer = """
    \(String(repeating: "prose ", count: 60))

    ```swift
    let line = \"\(String(repeating: "code", count: 40))\"
    ```

    | Name | Description |
    | --- | --- |
    | one | \(String(repeating: "cell ", count: 40)) |
    """

  @Test func wrappedTheRenderedTranscriptKeepsToTheWidth() {
    let row = StaticMarkdownRows.answer(Self.longAnswer, wraps: true)
    _ = row.layout(forWidth: 240)
    #expect(row.extent <= 240.5)
    #expect(abs(row.frame.width - 240) < 0.5)
  }

  /// A table whose words can't fit the width (a long path) runs on, even with wraps on: its
  /// fill and clip reach as far as its cells and rules, so the scroller shows all of it.
  @Test func wrappedATableTooWideForItsWordsRunsOnUnclipped() throws {
    let path = "/" + String(repeating: "abcdefghi/", count: 6)
    let markdown = "| Name | Path |\n| --- | --- |\n| one | \(path) |"
    let block = try #require(MarkdownBlocks.parse(markdown).first)
    var ops: [StaticMarkdownLayout.Op] = []
    _ = StaticMarkdownLayout.layout(block, at: .zero, width: 240, wraps: true, into: &ops)
    let clip = try #require(
      ops.lazy.compactMap { op -> NSRect? in
        guard case .beginClip(let rect, _) = op else { return nil }
        return rect
      }.first)
    let extent = StaticMarkdownLayout.extent(of: ops)
    #expect(extent > 240, "the path doesn't fit")
    #expect(extent <= clip.maxX, "nothing past the clip")
  }

  @Test func unwrappedTheRenderedTranscriptRunsOnPastTheWidth() {
    let wrapped = StaticMarkdownRows.answer(Self.longAnswer, wraps: true)
    let unwrapped = StaticMarkdownRows.answer(Self.longAnswer, wraps: false)
    let wrappedHeight = wrapped.layout(forWidth: 240)
    let unwrappedHeight = unwrapped.layout(forWidth: 240)
    #expect(unwrapped.extent > 1000, "the long lines run on")
    #expect(unwrapped.frame.width == unwrapped.extent)
    #expect(unwrappedHeight < wrappedHeight, "the code block and the table run on")
  }

  @Test func turningWrapOffAndOnUnwrapsAndWrapsTheTranscript() throws {
    let pane = ProtocolPane()
    pane.receive(.output(.message(.answer(text: Self.longAnswer))))
    let entry = try #require(pane.transcript.entries.last)
    #expect(pane.renderedWraps, "on by default")
    #expect(StaticRowFactory.inputs(for: entry, in: pane).wrapsLines)
    pane.renderedWraps = false
    #expect(!StaticRowFactory.inputs(for: entry, in: pane).wrapsLines, "the answer's row is rebuilt unwrapped")
    pane.renderedWraps = true
    #expect(StaticRowFactory.inputs(for: entry, in: pane).wrapsLines)
  }

  // MARK: The Text view's layout

  /// A Text view as the controller sets one up, its text a long line and a short one.
  func textView(wraps: Bool) -> (NSScrollView, PlainTranscriptTextView) {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    scroll.hasVerticalScroller = true
    let view = PlainTranscriptTextView(usingTextLayoutManager: false)
    view.minSize = .zero
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    scroll.documentView = view
    PlainTranscriptController.layOut(view, in: scroll, wraps: wraps)
    let long = String(repeating: "word ", count: 80)
    view.textStorage?.append(PlainTranscriptStyle.plain(long + "\nshort"))
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    view.sizeToFit()
    return (scroll, view)
  }

  /// How many lines the text is laid out in.
  func lines(_ view: NSTextView) -> Int {
    guard let layout = view.layoutManager, let container = view.textContainer else { return 0 }
    var count = 0
    layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, _, _ in
      count += 1
    }
    return count
  }

  @Test func unwrappedALongLineRunsOnAndScrollsSideways() {
    let (scroll, view) = textView(wraps: false)
    #expect(lines(view) == 2)
    #expect(view.frame.width > scroll.contentSize.width, "wider than the pane")
    #expect(scroll.hasHorizontalScroller)
  }

  @Test func wrappedALongLineWrapsAtThePanesWidth() {
    let (scroll, view) = textView(wraps: true)
    #expect(lines(view) > 2)
    #expect(view.frame.width <= scroll.contentSize.width + 0.5)
    #expect(!scroll.hasHorizontalScroller)
  }

  @Test func turningWrapOnNarrowsTheViewAndScrollsBackToTheLeft() {
    let (scroll, view) = textView(wraps: false)
    scroll.contentView.scroll(to: NSPoint(x: 100, y: 0))
    PlainTranscriptController.layOut(view, in: scroll, wraps: true)
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    #expect(scroll.contentView.bounds.minX == 0)
    #expect(view.frame.width <= scroll.contentSize.width + 0.5)
    #expect(lines(view) > 2)
  }

  @Test func anUnwrappedViewIsNeverNarrowerThanThePane() {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    let view = PlainTranscriptTextView(usingTextLayoutManager: false)
    view.isVerticallyResizable = true
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    scroll.documentView = view
    PlainTranscriptController.layOut(view, in: scroll, wraps: false)
    view.textStorage?.append(PlainTranscriptStyle.plain("hi"))
    view.sizeToFit()
    #expect(view.frame.width >= scroll.contentSize.width - 0.5)
  }

  // MARK: Keeping the reader's place across a toggle

  /// A controller's Text view, 300 by 200, holding many long lines, laid out (not started:
  /// it watches no pane).
  func coordinator() -> PlainTranscriptController {
    let coordinator = PlainTranscriptController(pane: ProtocolPane(activityInterval: 3600))
    coordinator.scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    let text = (0..<60).map { "line \($0) " + String(repeating: "word ", count: 40) }
      .joined(separator: "\n")
    coordinator.textView.textStorage?.append(PlainTranscriptStyle.plain(text))
    settle(coordinator.textView)
    return coordinator
  }

  func settle(_ view: NSTextView) {
    view.layoutManager?.ensureLayout(for: view.textContainer!)
    view.sizeToFit()
  }

  @Test func followingTheEndStaysAtTheEndAcrossAToggle() {
    let coordinator = coordinator()
    coordinator.textView.scrollToEndOfDocument(nil)
    #expect(coordinator.isAtBottom)
    coordinator.setWraps(true)
    settle(coordinator.textView)
    #expect(coordinator.isAtBottom, "wrapping on makes the body taller")
    coordinator.setWraps(false)
    settle(coordinator.textView)
    #expect(coordinator.isAtBottom)
  }

  @Test func readingUpKeepsTheFirstVisibleLineAcrossAToggle() throws {
    let coordinator = coordinator()
    coordinator.place(20 * 210, offset: 0)
    let before = try #require(coordinator.firstVisible())
    #expect(before.index > 0)
    #expect(!coordinator.isAtBottom)
    coordinator.setWraps(true)
    settle(coordinator.textView)
    #expect(coordinator.firstVisible()?.index == before.index)
    coordinator.setWraps(false)
    settle(coordinator.textView)
    #expect(coordinator.firstVisible()?.index == before.index)
  }
}
