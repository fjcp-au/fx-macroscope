import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// The one test of `LinkPolicy`'s real Launch Services lookup (121304): a sandboxed process
/// can't reach it, so the rest of `LinkPolicyTests` use `withTestTypes`.
@Suite(.enabled(if: outsideTestsEnabled, "needs Launch Services; run via swift-test-outside"))
struct OutsideLinkPolicyTests {
  @Test func theRealLookupOpensTextImagesAndPDFs() throws {
    let scratch = try ScratchDir()
    for name in ["notes.txt", "notes.md", "shot.png", "paper.pdf"] {
      let file = try scratch.file(name)
      #expect(LinkPolicy.action(for: file) == .defaultApp(file), "\(name)")
    }
  }
}
