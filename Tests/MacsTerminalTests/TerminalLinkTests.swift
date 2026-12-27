import Foundation
import SwiftTerm
import Testing

import MacsModel
@testable import MacsTerminal

/// What a clicked terminal link opens: a local document — absolute, `~/` or relative to
/// the session's cwd, with an optional `:line` or `:line:col` — opens as the plain file,
/// the suffix dropped, with its default app (as a double-click in the Finder); any other
/// file or folder is shown in Finder; web and mail addresses open; any other scheme, a
/// remote session's paths and non-files do nothing (`LinkPolicy`, 205003).
/// `TerminalLink` is the decision, pure and filesystem-gated.
@MainActor
struct TerminalLinkTests {
  // MARK: route — shapes

  @Test func anAbsolutePathWithLineAndColumnOpensThePlainFile() throws {
    let path = try Self.touch("terminal-link-abs.swift")
    defer { try? FileManager.default.removeItem(atPath: path) }
    LinkPolicy.withTestTypes {
      #expect(TerminalLink.route("\(path):12:4", workingDirectory: nil) == .file(URL(fileURLWithPath: path)))
    }
  }

  @Test func anAbsolutePathWithOnlyALineOpensThePlainFile() throws {
    let path = try Self.touch("terminal-link-line.swift")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let url = try #require(
      LinkPolicy.withTestTypes { TerminalLink.target("\(path):7", workingDirectory: nil) })
    #expect(url.isFileURL)
    #expect(url.path == path, "no line number rides along")
  }

  @Test func aTildePathExpandsAgainstHome() throws {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let path = try Self.touch("terminal-link-tilde.txt")
    let tail = path.dropFirst(String(home.path).count + 1)
    defer { try? FileManager.default.removeItem(atPath: path) }
    LinkPolicy.withTestTypes {
      #expect(TerminalLink.target("~/\(tail)", workingDirectory: nil)?.path == path)
    }
  }

  @Test func aRelativePathResolvesAgainstTheWorkingDirectory() throws {
    let dir = try Self.makeDirectory("terminal-link-cwd")
    let path = try Self.touch("terminal-link-rel.swift", in: dir)
    defer { try? FileManager.default.removeItem(atPath: path) }
    LinkPolicy.withTestTypes {
      #expect(
        TerminalLink.route("terminal-link-rel.swift:3", workingDirectory: dir.path)
          == .file(URL(fileURLWithPath: path)))
    }
  }

  // MARK: route — non-files and non-routes

  @Test func webAndMailLinksStayNative() {
    #expect(
      TerminalLink.route("https://example.com/a", workingDirectory: nil)
        == .native(URL(string: "https://example.com/a")!))
    #expect(
      TerminalLink.route("mailto:f@example.com", workingDirectory: nil)
        == .native(URL(string: "mailto:f@example.com")!))
  }

  @Test func aMissingFileIsIgnored() {
    #expect(TerminalLink.route("/tmp/definitely-not-there-9812347.swift:1", workingDirectory: nil) == .ignore)
  }

  @Test func aRelativePathWithNoWorkingDirectoryIsIgnored() {
    #expect(TerminalLink.route("src/File.swift:2", workingDirectory: nil) == .ignore)
  }

  @Test func aRemoteSessionsNilDirectoryNeverRoutesLocalPaths() {
    // The remote exclusion: every path is unopenable on this Mac.
    #expect(TerminalLink.target("Sources/Foo.swift:12", workingDirectory: nil) == nil)
  }

  @Test func aBareWordIsIgnored() throws {
    let dir = try Self.makeDirectory("terminal-link-bare")
    // Existing directory, no suffix, no dot: not a file to open.
    #expect(
      TerminalLink.route(dir.lastPathComponent, workingDirectory: dir.deletingLastPathComponent().path)
        == .ignore)
  }

  @Test func aLoneColumnIsNotALineShape() throws {
    let path = try Self.touch("terminal-link-colon.txt:4")
    defer { try? FileManager.default.removeItem(atPath: path) }
    // `name.txt:4` where 4 is part of the FILENAME: the suffix must peel to a real
    // file, and `name.txt` (no such file) doesn't exist — ignored, not mis-routed.
    #expect(TerminalLink.route(path, workingDirectory: nil) == .ignore)
  }

  // MARK: route — the link policy (205003)

  @Test func aCommandFileIsRevealedNotOpened() throws {
    let path = try Self.touch("terminal-link-run.command")
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(TerminalLink.route(path, workingDirectory: nil) == .reveal(URL(fileURLWithPath: path)))
    #expect(TerminalLink.target(path, workingDirectory: nil) == nil)
  }

  @Test func aFileURLToACommandIsRevealedNotOpened() throws {
    let path = try Self.touch("terminal-link-url.command")
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(
      TerminalLink.route(URL(fileURLWithPath: path).absoluteString, workingDirectory: nil)
        == .reveal(URL(fileURLWithPath: path)))
  }

  @Test func aFolderIsRevealed() throws {
    let dir = try Self.makeDirectory("terminal-link-folder.d")
    defer { try? FileManager.default.removeItem(at: dir) }
    guard case .reveal(let url) = TerminalLink.route(dir.path, workingDirectory: nil) else {
      Issue.record("a folder is shown in Finder")
      return
    }
    #expect(url.path == dir.path)
  }

  @Test func otherSchemesAreIgnored() {
    for link in ["ssh://host", "fx-macroscope://open?path=/tmp", "gemini://example.com"] {
      #expect(TerminalLink.route(link, workingDirectory: nil) == .ignore, "\(link)")
    }
  }

  // MARK: the view's cmd-click (205003)

  /// The click SwiftTerm hands its delegate goes through the policy: a `.command` and an
  /// `ssh:` link never reach the system's open; a web address does.
  @Test func aCmdClickOpensOnlyWhatThePolicyAllows() throws {
    let path = try Self.touch("terminal-link-click.command")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let view = TerminalView(frame: .zero)
    let guardian = ClipboardReadGuard(installingOn: view)
    var opened: [URL] = []
    var revealed: [URL] = []
    var refused = 0
    guardian.opener = LinkOpener(
      open: { opened.append($0) }, reveal: { revealed.append($0) }, refuse: { refused += 1 })
    let delegate = try #require(view.terminalDelegate)
    for link in [path, "ssh://host", "https://example.com/a"] {
      delegate.requestOpenLink(source: view, link: link, params: [:])
    }
    #expect(opened == [URL(string: "https://example.com/a")!])
    #expect(revealed == [URL(fileURLWithPath: path)])
    #expect(refused == 1)
  }

  // MARK: hover pop-up (085434)

  @Test func aWebLinkHoverShowsItsAddressAndTheModifierHint() throws {
    let content = try #require(
      TerminalLink.hover(for: "https://example.com/page", workingDirectory: nil, needsCommand: true))
    #expect(content.target == "https://example.com/page")
    #expect(content.hints == "⌘-click opens it in its app")
    #expect(content.status == nil)
  }

  @Test func theHintDropsCommandWhenTheModeNeedsNone() throws {
    let content = try #require(
      TerminalLink.hover(for: "https://example.com/", workingDirectory: nil, needsCommand: false))
    #expect(content.hints == "click opens it in its app")
  }

  @Test func aDocumentHoverShowsItsPathWithoutTheLineSuffix() throws {
    let path = try Self.touch("terminal-hover-doc.swift")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let content = try #require(
      LinkPolicy.withTestTypes {
        TerminalLink.hover(for: "\(path):12:4", workingDirectory: nil, needsCommand: true)
      })
    #expect(content.target == URL(fileURLWithPath: path).path)
    #expect(content.hints == "⌘-click opens it")
  }

  @Test func aFolderHoverSaysItShowsInFinder() throws {
    let dir = try Self.makeDirectory("terminal-hover-folder.d")
    defer { try? FileManager.default.removeItem(at: dir) }
    let content = try #require(
      TerminalLink.hover(for: dir.path, workingDirectory: nil, needsCommand: true))
    #expect(content.hints == "⌘-click shows it in Finder")
  }

  @Test func aLinkAClickIgnoresHasNoHover() {
    #expect(TerminalLink.hover(for: "not-a-link-at-all", workingDirectory: nil, needsCommand: true) == nil)
    #expect(TerminalLink.hover(for: "ssh://host/", workingDirectory: nil, needsCommand: true) == nil)
  }

  // MARK: helpers

  /// An empty file under the process cwd (a sandbox-safe scratch), created and
  /// returned as its absolute path.
  private static func touch(_ name: String, in dir: URL? = nil) throws -> String {
    let base = dir ?? URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appending(path: "tmp/terminal-link-tests")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let file = base.appending(path: name)
    try Data().write(to: file)
    return file.path
  }

  /// A directory under the process cwd (a sandbox-safe scratch).
  private static func makeDirectory(_ name: String) throws -> URL {
    let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appending(path: "tmp/terminal-link-tests")
      .appending(path: name)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
}
