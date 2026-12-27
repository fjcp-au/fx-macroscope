import Foundation
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The standing audit between the `macs` shim and the app's `OpenRequest` (the human, 13 Oct:
/// "the two sides can drift silently"). The shim decides what it can so errors land in
/// the terminal; these tests run it as a real process — a fake `open` captures the
/// handoff URL — and check the app reads that URL as the shim meant it: the same path,
/// and conversation, in a macrospace the app finds too. Runs the shim as a
/// real `/bin/sh` process, fine in the sandbox and on the host alike.
@MainActor
struct MacsShimParityTests {

  private let workspace = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  private let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("tmp/mac-parity", isDirectory: true)
  private let shim = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("scripts/macs")
  private let fakeBin = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("tmp/mac-parity/.fakebin", isDirectory: true)
  private let urlFile = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("tmp/mac-parity/.fakebin/last-url", isDirectory: false)

  /// What the shim should do for a case.
  private enum Expected: Equatable {
    /// `open` was called with this path and conversation.
    case opens(path: String, conversation: String?)
    /// The shim refused; its stderr contains this text (case-insensitive compare).
    case fails(contains: String)
  }

  // MARK: Fixtures

  /// `tmp/mac-parity/ms`, a macrospace (`.macrospace/config.toml`) holding microspace
  /// `a` (with `a/sub` and the file `a/notes.txt`) and a plain folder `plain dir`.
  private func macrospace() throws -> URL {
    let ms = root.appendingPathComponent("ms", isDirectory: true)
    for dir in [".macrospace", "a/.microspace", "a/sub", "plain dir"] {
      try FileManager.default.createDirectory(
        at: ms.appendingPathComponent(dir), withIntermediateDirectories: true)
    }
    try Data("format = \"fx-macrospace-config\"\nversion = 2\n".utf8)
      .write(to: ms.appendingPathComponent(".macrospace/config.toml"))
    try Data("x".utf8).write(to: ms.appendingPathComponent("a/notes.txt"))
    return ms.resolvingSymlinksInPath()
  }

  /// A directory earlier in `PATH` than everything else, holding an `open` that writes the
  /// URL it was handed to `$MACS_PARITY_URL_FILE` and exits 0 — `open`'s success, without
  /// LaunchServices.
  private func installFakeOpen() throws {
    try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
    let script = """
      #!/bin/sh
      for word in "$@"; do
        case "$word" in
          fx-macroscope://*) printf '%s' "$word" > "$MACS_PARITY_URL_FILE" ;;
        esac
      done
      exit 0
      """
    let fake = fakeBin.appendingPathComponent("open")
    try Data(script.utf8).write(to: fake, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
  }

  /// Runs the shim with a minimal PATH plus the fake `open` first. Returns the exit
  /// status, the stderr text, and — when the shim handed off — the handoff URL.
  private func runShim(
    _ arguments: [String], in directory: URL? = nil, home: String = NSHomeDirectory()
  ) throws -> (
    status: Int32, stderr: String, url: String?
  ) {
    try installFakeOpen()
    try? FileManager.default.removeItem(at: urlFile)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [shim.path] + arguments
    process.environment = [
      "PATH": fakeBin.path + ":/usr/bin:/bin:/usr/sbin:/sbin",
      "FX_MACROSCOPE_APP": "/usr/bin/true",
      "MACS_PARITY_URL_FILE": urlFile.path,
      "HOME": home,
      "PWD": (directory ?? workspace).path,
    ]
    process.currentDirectoryURL = directory ?? workspace
    let stderr = Pipe()
    process.standardError = stderr
    process.standardOutput = Pipe()
    try process.run()
    process.waitUntilExit()
    let text = String(
      decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let url = try? String(contentsOf: urlFile, encoding: .utf8)
    return (process.terminationStatus, text, url)
  }

  private func assertShim(
    _ arguments: [String], in directory: URL? = nil, _ expected: Expected
  ) throws {
    let run = try runShim(arguments, in: directory)
    switch expected {
    case .opens(let path, let conversation):
      #expect(run.status == 0, "shim refused \(arguments): \(run.stderr)")
      guard let url = run.url.flatMap(URL.init(string:)), let request = OpenRequest(url: url)
      else {
        Issue.record("no handoff URL the app takes for \(arguments) (stderr: \(run.stderr))")
        return
      }
      #expect(request.path.path == path, "path for \(arguments)")
      #expect(run.url?.contains("shell") == false, "no shell flag for \(arguments)")
      #expect(request.conversation == conversation, "conversation for \(arguments)")
      // The app finds the same macrospace the shim did.
      guard case .macrospace = request.target() else {
        Issue.record("the app doesn't place \(path) in a macrospace")
        return
      }
    case .fails(let text):
      #expect(run.status != 0, "shim opened \(arguments)")
      #expect(run.url == nil, "shim handed off anyway: \(run.url ?? "")")
      #expect(
        run.stderr.lowercased().contains(text.lowercased()),
        "stderr “\(run.stderr)” lacks “\(text)”")
    }
  }

  // MARK: The audits

  @Test func pathsInsideAMacrospaceOpenAsTheAppReadsThem() throws {
    let ms = try macrospace()
    try assertShim([ms.path], .opens(path: ms.path, conversation: nil))
    let a = ms.appendingPathComponent("a").path
    try assertShim([a], .opens(path: a, conversation: nil))
    try assertShim(
      ["\(a)/notes.txt"], .opens(path: a, conversation: nil))
    let plain = ms.appendingPathComponent("plain dir").path
    try assertShim([plain], .opens(path: plain, conversation: nil))
    try assertShim(["\(a):dev-docs"], .opens(path: a, conversation: "dev-docs"))
    try assertShim(["\(a):"], .opens(path: a, conversation: nil))
  }

  @Test func relativePathsAndNoPathAreTheCurrentDirectory() throws {
    let ms = try macrospace()
    let a = ms.appendingPathComponent("a")
    try assertShim([], in: a, .opens(path: a.path, conversation: nil))
    try assertShim(["sub"], in: a, .opens(path: a.path + "/sub", conversation: nil))
    try assertShim([".:x"], in: a, .opens(path: a.path, conversation: "x"))
  }

  @Test func whatTheShimRefuses() throws {
    let ms = try macrospace()
    let a = ms.appendingPathComponent("a").path
    try assertShim([ms.appendingPathComponent("never-made").path], .fails(contains: "no such file or directory"))
    try assertShim(["--shell", a], .fails(contains: "usage"))
    try assertShim(["--bogus", a], .fails(contains: "usage"))
    try assertShim([a, a], .fails(contains: "usage"))
  }

  /// The shim keeps no data, so `--check-data` reports nothing and succeeds (fresh-install
  /// design), without opening anything.
  @Test func checkDataFindsNothingAndOpensNothing() throws {
    let result = try runShim(["--check-data"])
    #expect(result.status == 0)
    #expect(result.stderr.isEmpty)
    #expect(result.url == nil)
  }

  /// The root, which holds the home folder, is refused on both sides (no macrospace,
  /// step 3: MICA won't open it anonymously).
  @Test func theRootIsRefusedOnBothSides() throws {
    guard MacroSpaceFolder.root(containing: URL(fileURLWithPath: "/")) == nil,
      AnonymousMacroSpace.microspace(containing: URL(fileURLWithPath: "/")) == nil
    else { return }
    try assertShim(["/"], .fails(contains: "holds the home folder"))
    let root = URL(fileURLWithPath: "/")
    #expect(OpenRequest.place(of: root) == .holdsHome(root))
  }

  /// No macrospace, steps 2 and 3: a path in a microspace outside every macrospace opens
  /// (in the "(no macrospace)" window), and the app places it in the same microspace; a
  /// plain folder there opens as itself, unless it holds the home folder. Needs a folder
  /// outside every macrospace, which the sandbox can't write (its temp dir is the
  /// workspace's tmp/, inside fx-agents): on the host, `/private/tmp`.
  @Test(.enabled(if: outsideTestsEnabled, "needs /private/tmp; run via swift-test-outside"))
  func aPathInALoneMicrospaceOpensOnBothSides() throws {
    let base = URL(fileURLWithPath: "/private/tmp/macs-lone-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    for dir in ["lone/.microspace", "lone/sub", "plain/home"] {
      try FileManager.default.createDirectory(
        at: base.appendingPathComponent(dir), withIntermediateDirectories: true)
    }
    guard MacroSpaceFolder.root(containing: base) == nil else { return }
    // The shim's paths are `cd -P`'s (/private/tmp); the app's microspace is Foundation's
    // resolved one (/tmp).
    let shimLone = base.appendingPathComponent("lone").path
    let sub = shimLone + "/sub"
    let lone = base.appendingPathComponent("lone").resolvingSymlinksInPath()
    for (arguments, path, conversation) in [
      ([shimLone], shimLone, nil as String?),
      ([sub], sub, nil),
      (["\(shimLone):dev-docs"], shimLone, "dev-docs"),
    ] {
      let run = try runShim(arguments)
      #expect(run.status == 0, "shim refused \(arguments): \(run.stderr)")
      let url = try #require(run.url.flatMap(URL.init(string:)))
      let request = try #require(OpenRequest(url: url))
      #expect(request.path.path == path)
      #expect(request.conversation == conversation)
      #expect(request.target() == .loneMicroSpace(lone), "the app places \(arguments) there too")
    }
    let shimPlain = base.appendingPathComponent("plain").path
    let plain = base.appendingPathComponent("plain").resolvingSymlinksInPath()
    let opened = try runShim([shimPlain])
    #expect(opened.status == 0, "shim refused a plain folder: \(opened.stderr)")
    let request = try #require(opened.url.flatMap(URL.init(string:)).flatMap(OpenRequest.init))
    #expect(request.target() == .plainFolder(plain), "the app opens the plain folder too")
    // A folder holding the home folder: refused by both.
    let home = base.appendingPathComponent("plain/home")
    let refused = try runShim([shimPlain], home: home.path)
    #expect(refused.status != 0)
    #expect(refused.stderr.contains("holds the home folder"))
    #expect(OpenRequest.place(of: plain, home: home) == .holdsHome(plain))
  }

  /// The shim's POSIX-sh percent-encoder (no python3, review ISSUE-017) round-trips
  /// spaces, reserved characters and multi-byte UTF-8 in both the path and the
  /// conversation, and leaves only unreserved bytes bare.
  @Test func awkwardPathsAndConversationsRoundTripThroughTheEncoder() throws {
    let ms = try macrospace()
    let odd = ms.appendingPathComponent("odd dir & ü€=?#%+")
    try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
    let run = try runShim(["\(odd.path):conv ü&x"])
    #expect(run.status == 0, "shim refused: \(run.stderr)")
    let url = try #require(run.url)
    let components = try #require(URLComponents(string: url))
    #expect(components.queryItems?.first { $0.name == "path" }?.value == odd.path)
    #expect(components.queryItems?.first { $0.name == "conversation" }?.value == "conv ü&x")
    let query = try #require(components.percentEncodedQuery)
    let bare = query.unicodeScalars.filter {
      !CharacterSet.alphanumerics.contains($0) && !"-._~%=&".unicodeScalars.contains($0)
    }
    #expect(bare.isEmpty, "unencoded bytes in \(query)")
  }
}
