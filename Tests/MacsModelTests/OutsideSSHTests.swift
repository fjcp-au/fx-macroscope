import Foundation
import Testing
import MacsTestSupport

@testable import MacsModel

/// A real `ssh localhost` round trip. Needs the host (the sandbox blocks ssh's network and
/// `~/.ssh`), and Remote Login on with key-based auth to localhost; when ssh can't connect
/// the test returns early rather than fail, since that's machine setup, not a bug —
/// except under `FX_MACROSCOPE_REQUIRE_SSH=1` (CI, which sets ssh up), where it fails.
@Suite(.enabled(if: outsideTestsEnabled, "needs ssh to localhost; run via swift-test-outside"))
struct OutsideSSHLocalhostTests {
  @Test func listsHomeOverRealSSH() async throws {
    let host = SSHHost(name: "localhost", destination: "localhost")
    let result = await ProcessRunner().list("~", on: host)
    if case .failure(.connection(let why)) = result {
      // CI sets up ssh to localhost and asks for this to be a real failure, so the
      // round trip can't pass there without having happened.
      if ProcessInfo.processInfo.environment["FX_MACROSCOPE_REQUIRE_SSH"] == "1" {
        Issue.record("ssh to localhost failed: \(why)")
      } else {
        print("SSH localhost round trip skipped: \(why)")
      }
      return
    }
    let listing = try result.get()
    #expect(listing.path.hasPrefix("/"))
    print("SSH localhost round trip OK: \(listing.path), \(listing.entries.count) folders")
  }
}
