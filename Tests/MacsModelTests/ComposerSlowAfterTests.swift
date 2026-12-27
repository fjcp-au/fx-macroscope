import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// `[macroscope] composer-slow-after` (175625): no built-in value, so a missing one is an error.
struct ComposerSlowAfterTests {
  let scratch: ScratchDir
  init() throws { scratch = try ScratchDir() }

  private func user(_ body: String?) throws -> URL {
    let dir = scratch.url.appendingPathComponent("user")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let body {
      let text = "format = \"fx-macrospace-config\"\nversion = 2\n\n[macroscope]\n" + body
      try text.write(
        to: dir.appendingPathComponent("macrospace.toml"), atomically: true, encoding: .utf8)
    }
    return dir
  }

  @Test func readsTheSeconds() throws {
    #expect(try ComposerSlowAfter.resolve(userDirectory: user("composer-slow-after = 5\n")) == 5)
  }

  @Test func aMissingSettingIsAnError() throws {
    #expect(throws: ComposerSlowAfter.Missing.self) {
      try ComposerSlowAfter.resolve(userDirectory: user(nil))
    }
    #expect(throws: ComposerSlowAfter.Missing.self) {
      try ComposerSlowAfter.resolve(userDirectory: user("send-editor-context = true\n"))
    }
  }

  @Test func zeroOrNonsenseIsRefused() throws {
    #expect(throws: (any Error).self) {
      try ComposerSlowAfter.resolve(userDirectory: user("composer-slow-after = 0\n"))
    }
  }
}
