import Foundation
import Testing

/// No bare key approves (macs-7, 29 Nov): the approval card's Approve takes a click. A
/// SwiftUI shortcut can't be pressed in a unit test, so this reads the views' source; every
/// check first expects to have found what it reads, so an empty scan fails rather than passes.
/// Command-Return at a gate with choices (C1) is a manual check, in the design.
struct ApprovalKeysTests {
  private static let views = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/fx-macroscope/Views")

  /// Every Swift file under Views/, by path and text.
  private func viewSources() throws -> [(path: String, text: String)] {
    let files = FileManager.default.enumerator(at: Self.views, includingPropertiesForKeys: nil)
    var found: [(String, String)] = []
    while let url = files?.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      found.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
    }
    return found
  }

  /// The approval card's own source: from its declaration to the next top-level struct.
  private func approvalCard() throws -> String? {
    for (_, text) in try viewSources() {
      guard let start = text.range(of: "struct ApprovalCard") else { continue }
      let rest = text[start.upperBound...]
      let end = rest.range(
        of: #"\n(private |fileprivate )?struct "#, options: .regularExpression)
      return String(rest[..<(end?.lowerBound ?? rest.endIndex)])
    }
    return nil
  }

  /// Return with empty modifiers, however it is written.
  private static let bareReturn = try! NSRegularExpression(
    pattern: #"keyboardShortcut\(\s*(\.return|KeyEquivalent\.return|"\\r"|KeyEquivalent\("\\r"\))\s*,\s*modifiers:\s*\[\s*\]\s*\)"#)

  private func matches(_ regex: NSRegularExpression, _ text: String) -> Int {
    regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
  }

  @Test func theRegexCatchesEveryWayOfWritingABareReturn() {
    for written in [
      ".keyboardShortcut(.return, modifiers: [])",
      ".keyboardShortcut(KeyEquivalent.return, modifiers: [ ])",
      #".keyboardShortcut("\r", modifiers: [])"#,
      #".keyboardShortcut( KeyEquivalent("\r") ,modifiers:[] )"#,
    ] {
      #expect(matches(Self.bareReturn, written) == 1, "\(written)")
    }
    #expect(matches(Self.bareReturn, ".keyboardShortcut(.return, modifiers: .command)") == 0)
  }

  @Test func noViewAnswersToABareReturn() throws {
    let sources = try viewSources()
    #expect(sources.count > 1, "the scan of Views/ found no files")
    #expect(sources.contains { $0.text.contains("struct ApprovalCard") })
    for (path, text) in sources {
      #expect(matches(Self.bareReturn, text) == 0, "a bare Return in \(path)")
    }
  }

  @Test func theCardHasNoDefaultActionAndNoSubmit() throws {
    let card = try #require(try approvalCard(), "no file declares ApprovalCard")
    #expect(card.contains("Button(\"Approve\")"), "the card's extract is not the card")
    #expect(!card.contains(".defaultAction"), "the default action is Return")
    #expect(!card.contains(".onSubmit"), "a field's Return would decide by key")
  }

  @Test func onlyTheApproveButtonSendsAYes() throws {
    let card = try #require(try approvalCard())
    let yeses = card.components(separatedBy: "decide(\"y\"").count - 1
    #expect(yeses == 1, "a second path to y (a field's Return, say) would approve by key")
  }
}
