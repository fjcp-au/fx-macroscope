import Foundation
import Testing

@testable import MacsModel

/// The scp bridge's testable halves: staging (real files, real prepared saves) and
/// the argv builders (ssh/scp command lines). The transfer itself runs real processes
/// against a real host — no test does that; CI's network is not a fixture.
@MainActor
struct SCPBridgeTests {
  private func tempDir(_ name: String) -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "fxma-scp-tests-\(name)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private var png: Data {
    // A real 1×1 PNG: ImageIO must decode it, and it's kept byte for byte.
    Data([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0xDA, 0x63, 0xFC, 0xCF, 0xC0, 0x50,
      0x0F, 0x00, 0x04, 0x85, 0x01, 0x80, 0x84, 0xA9, 0x8C, 0x21, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
      0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ])
  }

  @Test func stagingSavesImagesAndSkipsNonImageData() {
    let staging = tempDir("stage")
    let (files, results) = SCPBridge.stage([png, Data("not an image".utf8), png], stamp: "20261024-120000", into: staging)
    #expect(files.count == 2, "the non-image datum is skipped, never half-written")
    #expect(results.count == 3, "every datum has a result, for the composer's report")
    #expect(PastedImage.report(results).warnings == "image 2 not attached: not an image MACS can read")
    #expect(files[0].name == "paste-20261024-120000-1.png")
    #expect(files[1].name == "paste-20261024-120000-3.png", "the index is paste ORDER: the skipped datum holds 2, as a local paste numbers it")
    #expect(FileManager.default.fileExists(atPath: files[0].url.path))
    SCPBridge.cleanUp(staging)
    #expect(!FileManager.default.fileExists(atPath: staging.path), "cleanup removes the staging folder whole")
  }

  @Test func stagingNothingProducesNoFiles() {
    let staging = tempDir("empty")
    #expect(SCPBridge.stage([], stamp: "x", into: staging).files.isEmpty)
    #expect(SCPBridge.stage([Data("junk".utf8)], stamp: "x", into: staging).files.isEmpty)
    SCPBridge.cleanUp(staging)
  }

  @Test func stagingDirectoryLivesUnderTmpDirPerStamp() {
    let a = SCPBridge.stagingDirectory(stamp: "20261024-120000")
    let b = SCPBridge.stagingDirectory(stamp: "20261024-120001")
    #expect(a.path.contains("fxma-paste-20261024-120000"))
    #expect(a != b, "two pastes never share staging")
    #expect(a.path.hasPrefix(FileManager.default.temporaryDirectory.path))
  }

  @Test func remoteFolderIsTheMicrospacesPastedBox() {
    let target = LaunchCommand.RemoteTarget(host: SSHHost(name: "laptop", destination: "user@laptop.local"), path: "/home/me/proj")
    #expect(SCPBridge.remoteFolder(target) == "/home/me/proj/tmp/pasted")
  }

  @Test func mkdirArgumentsQuoteThePathAndBatchMode() {
    let host = SSHHost(name: "laptop", destination: "user@laptop.local", port: 2222)
    let target = LaunchCommand.RemoteTarget(host: host, path: "/home/me/my proj")
    let argv = SCPBridge.mkdirArguments(target)
    #expect(argv.prefix(2) == ["-o", "BatchMode=yes"])
    #expect(argv.contains("ServerAliveInterval=30"), "the session's keepalive options ride along")
    #expect(argv.contains("-p"), "the host's port rides along")
    #expect(argv.last == "mkdir -p '/home/me/my proj/tmp/pasted'", "a shell command, so the path is shell-quoted")
    #expect(argv.contains("--") == true)
    #expect(argv.dropLast().last! == "user@laptop.local")
  }

  @Test func scpArgumentsCopyEveryStagedFileToTheTrailingSlashFolder() {
    let host = SSHHost(name: "laptop", destination: "user@laptop.local")
    let target = LaunchCommand.RemoteTarget(host: host, path: "/home/me/proj")
    let staging = tempDir("argv")
    let files = SCPBridge.stage([png, png], stamp: "20261024-120000", into: staging).files
    let argv = SCPBridge.scpArguments(files, target)
    #expect(argv.prefix(2) == ["-o", "BatchMode=yes"])
    #expect(argv.contains("--"))
    #expect(argv.suffix(3) == [files[0].url.path, files[1].url.path, "user@laptop.local:/home/me/proj/tmp/pasted/"], "the trailing slash makes the remote a directory copy; the path is NOT shell-quoted — scp speaks SFTP, quoting would put literal quotes in the name")
    SCPBridge.cleanUp(staging)
  }

  @Test func transferReportsFailureWhenTheHostRefuses() async throws {
    let target = LaunchCommand.RemoteTarget(
      host: SSHHost(name: "nowhere", destination: "no-such-host.fxma-test.invalid"),
      path: "/tmp")
    let files = [SCPBridge.Staged(name: "paste-x-1.png", url: URL(fileURLWithPath: "/tmp/fxma-scp-tests-nothing.png"))]
    var message: String?
    SCPBridge.transfer(files, to: target) { result in
      if case .failure(let failure) = result { message = failure.message }
    }
    // The completion is asynchronous (a real process, then a hop to the main actor).
    for _ in 0..<200 where message == nil {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(message != nil, "an unresolvable host fails visibly, not silently")
    #expect(message?.contains("failed") == true)
  }
}
