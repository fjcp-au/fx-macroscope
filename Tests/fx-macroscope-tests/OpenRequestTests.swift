import Foundation
import Testing

@testable import fx_macroscope

/// The handoff URL parsed once (path, conversation), and where it opens: real
/// folders under the sandbox-friendly `tmp/`, so the filesystem leg runs for real.
@MainActor
struct OpenRequestTests {
  private func request(_ query: String) throws -> OpenRequest {
    let url = try #require(URL(string: "fx-macroscope://open?\(query)"))
    return try #require(OpenRequest(url: url))
  }

  @Test func parsesThePathAndTheConversation() throws {
    let request = try request("path=/a/b%20c&conversation=abc")
    #expect(request.path.path == "/a/b c")
    #expect(request.conversation == "abc")
  }

  @Test func thePathsSuffixIsTheConversation() throws {
    #expect(try request("path=/a/b:c:d").path.path == "/a/b:c")
    #expect(try request("path=/a/b:c:d").conversation == "d")
    #expect(try request("path=/a/b:c:d&conversation=e").conversation == "d", "the suffix wins")
  }

  /// Plain shells went in v1.105.0: an older shim's `shell=1` is ignored.
  @Test func anOldShellFlagIsIgnored() throws {
    let old = try request("path=/a/b:c&shell=1")
    #expect(old == (try request("path=/a/b:c")))
    #expect(old.conversation == "c")
  }

  @Test func theTildeExpands() throws {
    #expect(try request("path=~/x").path.path == NSHomeDirectory() + "/x")
  }

  @Test func rejectsOtherSchemesHostsAndMissingPath() {
    #expect(OpenRequest(url: URL(string: "https://open?path=/x")!) == nil)
    #expect(OpenRequest(url: URL(string: "fx-macroscope://close?path=/x")!) == nil)
    #expect(OpenRequest(url: URL(string: "fx-macroscope://open?shell=1")!) == nil)
  }

  @Test func splitsOnTheLastColonOnly() {
    #expect(OpenRequest.splitConversation("/a/b") == ("/a/b", nil))
    #expect(OpenRequest.splitConversation("/a/b:") == ("/a/b", nil))
    #expect(OpenRequest.splitConversation(":abc") == (":abc", nil))
    #expect(OpenRequest.splitConversation("/a:b:c") == ("/a:b", "c"))
  }

  @Test func targetsTheMacrospaceHoldingThePath() throws {
    let scratch = URL(fileURLWithPath: "tmp/open-request-tests").absoluteURL
      .standardizedFileURL
    defer { try? FileManager.default.removeItem(at: scratch) }
    let root = scratch.appendingPathComponent("ms")
    let inner = root.appendingPathComponent("a/b")
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".macrospace"), withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent(".macrospace/config.toml"))
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)

    guard case .macrospace(let found) = try request("path=\(inner.path)").target() else {
      Issue.record("no macrospace found")
      return
    }
    #expect(found.path == root.path)
    let missing = root.appendingPathComponent("nope")
    #expect(try request("path=\(missing.path)").target() == .missing(missing))
  }
}
