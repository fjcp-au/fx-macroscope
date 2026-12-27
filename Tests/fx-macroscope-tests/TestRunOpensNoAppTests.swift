import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A test run must never reach the Mac's real apps (085937): outside the app bundle the
/// Mac's own Open With lists no apps and opens nothing.
@MainActor
struct TestRunOpensNoAppTests {
  @Test func openWithListsNoRealAppsInATestRun() throws {
    let scratch = try ScratchDir()
    let folder = scratch.url.appendingPathComponent("x")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(OpenWithApps.mac.apps(folder).isEmpty)
    #expect(OpenWithApps.mac.defaultApp(folder) == nil)
  }
}
