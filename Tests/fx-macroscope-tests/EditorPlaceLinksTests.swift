import EditorCore
import Foundation
@testable import MacsEditor
import Testing

@testable import fx_macroscope

/// The transcript's file links, and the places in them (`EditorPlace`); in the app because
/// `TranscriptFileLinks` is (they were in `EditorPlacesTests` before the split).
@MainActor
struct EditorPlaceLinksTests {
  private let base = URL(fileURLWithPath: "/ms")
  private func isFile(_ url: URL) -> Bool {
    ["/ms/Sources/App.swift", "/ms/README.md"].contains(url.path)
  }

  @Test func inlineCodeNamingAFileBecomesALink() {
    let markdown = "See `Sources/App.swift:42` and `README.md#L3-L5`, not `let x = 1` or `nope/x.rs`."
    let linked = TranscriptFileLinks.linkify(markdown, base: base, macrospace: nil, isFile: isFile)
    #expect(
      linked
        == "See [`Sources/App.swift:42`](fx-macroscope-file:Sources/App.swift:42) and [`README.md#L3-L5`](fx-macroscope-file:README.md%23L3-L5), not `let x = 1` or `nope/x.rs`."
    )
  }

  @Test func fencesAndLinksAreLeftAlone() {
    let markdown = "```\n`Sources/App.swift`\n```\n[`README.md`](README.md)"
    #expect(TranscriptFileLinks.linkify(markdown, base: base, macrospace: nil, isFile: isFile) == markdown)
  }

  @Test func aClickedLinkNamesItsFileAndPlace() throws {
    let made = try #require(URL(string: "fx-macroscope-file:README.md%23L3-L5"))
    let target = try #require(TranscriptFileLinks.target(of: made, base: base, macrospace: nil))
    #expect(target.file.path == "/ms/README.md")
    #expect(target.place == EditorPlace(line: 3, endLine: 5))

    let written = try #require(URL(string: "Sources/App.swift:42:7"))
    let place = try #require(TranscriptFileLinks.target(of: written, base: base, macrospace: nil))
    #expect(place.file.path == "/ms/Sources/App.swift")
    #expect(place.place == EditorPlace(line: 42, column: 7))

    #expect(TranscriptFileLinks.target(of: URL(string: "https://example.com/a.rs:4")!, base: base, macrospace: nil) == nil)
  }

  // The rule itself is fx-scopekit's `FileLinks` (060530, its `FileLinksTests`); these test the wrapping.
  private let root = URL(fileURLWithPath: "/ws")
  private let from = URL(fileURLWithPath: "/ws/ms")

  @Test func aFileURLWithAFragmentKeepsItsPlace() throws {
    let url = try #require(URL(string: "file:///ws/arch/docs/a.svg#L42"))
    let target = try #require(TranscriptFileLinks.target(of: url, base: from, macrospace: root))
    #expect(target.file.path == "/ws/arch/docs/a.svg")
    #expect(target.place == EditorPlace(line: 42))
  }

  @Test func aFileURLOfAnotherHostIsRefused() throws {
    let url = try #require(URL(string: "file://otherhost/ws/arch/a.svg"))
    #expect(TranscriptFileLinks.target(of: url, base: from, macrospace: root) == nil)
  }

  @Test func aLinkIsDecodedOnce() throws {
    let file = try #require(URL(string: "file:///ws/arch/a%20b.md"))
    #expect(TranscriptFileLinks.target(of: file, base: from, macrospace: root)?.file.path == "/ws/arch/a b.md")
    let code = try #require(URL(string: "fx-macroscope-file:a%2520b.md"))
    #expect(TranscriptFileLinks.target(of: code, base: from, macrospace: root)?.file.path == "/ws/ms/a%20b.md")
  }

  @Test func aFileOutsideEveryMicrospaceIsKeptForFinder() {
    let found = TranscriptFileLinks.resolve("/elsewhere/a.svg", base: from, macrospace: root)
    #expect(found?.file.path == "/elsewhere/a.svg")
  }
}
