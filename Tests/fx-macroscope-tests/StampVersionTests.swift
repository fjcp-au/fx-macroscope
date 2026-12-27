import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// `scripts/stamp-version`, which `make-app` runs on the bundle's Info.plist: the
/// version is `scripts/app-version`, exactly for a clean tagged release and with
/// `+dev.<hash>` otherwise, and the build is HEAD's commit count. Runs the real script
/// against this checkout, so it holds whatever state the tree is in.
struct StampVersionTests {
  private let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  @Test func itPrintsTheAppVersionAndTheCommitCount() async throws {
    let script = repo.appendingPathComponent("scripts/stamp-version").path
    let result = await ProcessRunner().run(script, ["--print"])
    #expect(result.status == 0, "\(result.stderr)")
    let parts = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: " ").map(String.init)
    try #require(parts.count == 2)
    let version = try String(
      contentsOf: repo.appendingPathComponent("scripts/app-version"), encoding: .utf8
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let stamped = parts[0]
    #expect(stamped == version || stamped.hasPrefix(version + "+dev."))
    if stamped != version {
      #expect(stamped.wholeMatch(of: /\d+\.\d+\.\d+\+dev\.[0-9a-f]{7,}(\.dirty)?/) != nil)
    }
    let count = await ProcessRunner().run(
      "/usr/bin/git", ["-C", repo.path, "rev-list", "--count", "HEAD"])
    #expect(parts[1] == count.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}
