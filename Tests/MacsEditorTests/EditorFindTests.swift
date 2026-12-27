import AppKit
import EditorCore
import Foundation
import MicroProtocol
import MacsTestSupport
import Testing

@testable import MacsEditor

/// Find (v1.95.0), the Mac's part: the system's find pasteboard behind `sharedFind`, and
/// the text view's highlights. The patterns, the templates and the moves are EditorCore's
/// own, tested in fx-scopekit.
@MainActor
struct EditorFindTests {
  final class FakeText {
    var string: String
    var selection = NSRange(location: 0, length: 0)
    var highlighted: [NSRange] = []
    var current: NSRange?
    var editable = true
    var undoNames: [String] = []

    init(_ string: String) { self.string = string }

    var text: EditorFind.Text {
      .init(
        string: { self.string },
        selection: { self.selection },
        select: { self.selection = $0 },
        highlight: { matches, _, current in
          self.highlighted = matches
          self.current = current
        },
        replace: { range, text, name in
          guard self.editable else { return false }
          self.string = (self.string as NSString).replacingCharacters(in: range, with: text)
          self.undoNames.append(name)
          return true
        },
        canEdit: { self.editable },
        focusText: {})
    }
  }

  /// A find over `string`, its shared string a private pasteboard (never the user's).
  private func find(_ string: String) -> (EditorFind, FakeText, NSPasteboard) {
    let fake = FakeText(string)
    let find = EditorFind()
    find.text = fake.text
    let pasteboard = NSPasteboard(name: .init("fx-macroscope-test-find-\(UUID().uuidString)"))
    find.sharedFind = .pasteboard(pasteboard)
    return (find, fake, pasteboard)
  }

  // MARK: - The system's find pasteboard

  @Test func theTextControllerSharesTheSystemsFindPasteboard() {
    #expect(EditorTextController().find.sharedFind != nil)
  }

  @Test(.pasteboard) func useSelectionForFindEscapesForARegexAndSharesIt() async {
    let (find, fake, pasteboard) = find("a.b a.b")
    fake.selection = NSRange(location: 0, length: 3)
    find.options.regex = true
    find.useSelectionForFind()
    #expect(find.query == #"a\.b"#)
    #expect(pasteboard.string(forType: .string) == "a.b", "the text, not the pattern")
  }

  @Test(.pasteboard) func commandGWithTheBarClosedUsesTheFindPasteboard() async {
    let (find, fake, pasteboard) = find("x foo y foo")
    pasteboard.clearContents()
    pasteboard.setString("foo", forType: .string)
    await find.next()
    #expect(!find.isShown)
    #expect(fake.selection == NSRange(location: 2, length: 3))
    await find.next()
    #expect(fake.selection == NSRange(location: 8, length: 3))
  }

  @Test(.pasteboard) func theQueryGoesToThePasteboardOnReturn() {
    let (find, _, pasteboard) = find("foo")
    find.query = "foo"
    find.writeFindPasteboard()
    #expect(pasteboard.string(forType: .string) == "foo")
  }

  // MARK: - In the text view

  @Test func theTextViewHighlightsOnlyWhatsInView() throws {
    let lines = (0..<2000).map { "line \($0) needle" }.joined(separator: "\n")
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    textView.text = lines
    textView.layoutSubtreeIfNeeded()
    let ns = lines as NSString
    var ranges: [NSRange] = []
    var at = NSRange(location: 0, length: ns.length)
    while case let found = ns.range(of: "needle", range: at), found.location != NSNotFound {
      ranges.append(found)
      at = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
    }
    textView.showFound(ranges, positions: ranges.map { _ in 0 }, current: ranges[0])
    #expect(textView.foundRanges.count == 2000)
    let drawn = textView.subviews.map(\.subviews.count).max() ?? 0
    #expect(drawn > 0 && drawn < 500, "only the viewport's matches have views: \(drawn)")
  }
}
