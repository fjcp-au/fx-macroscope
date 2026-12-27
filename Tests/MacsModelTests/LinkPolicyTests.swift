import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// What a clicked link may do (205003): web and mail addresses and plain documents open,
/// the window's files go to a viewer, every other file or folder is shown in Finder, and
/// every other scheme is refused. The file types come from Launch Services, which a sandboxed
/// process can't reach, so the tests that need a document's type use `withTestTypes` (121304);
/// `OutsideLinkPolicyTests` keeps the real lookup.
struct LinkPolicyTests {
  let scratch: ScratchDir

  init() throws { scratch = try ScratchDir() }

  // MARK: reveal: what runs

  @Test func aCommandFileIsRevealed() throws {
    let file = try scratch.file("run.command")
    #expect(LinkPolicy.action(for: file) == .reveal(file))
  }

  @Test func aFileWithAnExecuteBitIsRevealed() throws {
    let file = try scratch.file("notes.txt")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    #expect(LinkPolicy.action(for: file) == .reveal(file))
  }

  @Test func anAppBundleIsRevealed() throws {
    let app = try scratch.dir("Evil.app/Contents/MacOS")
      .deletingLastPathComponent().deletingLastPathComponent()
    #expect(revealed(LinkPolicy.action(for: app)) == app.path)
  }

  @Test func aJarAndAPythonScriptAreRevealed() throws {
    let jar = try scratch.file("tool.jar")
    let script = try scratch.file("tool.py")
    #expect(LinkPolicy.action(for: jar) == .reveal(jar))
    #expect(LinkPolicy.action(for: script) == .reveal(script))
  }

  @Test func aConfigurationProfileIsRevealed() throws {
    let profile = try scratch.file("settings.mobileconfig")
    #expect(LinkPolicy.action(for: profile) == .reveal(profile))
  }

  @Test func aTextSymlinkToACommandIsRevealed() throws {
    let target = try scratch.file("run.command")
    let link = scratch.url.appendingPathComponent("readme.txt")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(LinkPolicy.action(for: link) == .reveal(link))
  }

  @Test func aFileURLToACommandIsRevealed() throws {
    let file = try scratch.file("run.command")
    let url = try #require(URL(string: file.absoluteString))
    #expect(LinkPolicy.action(for: url) == .reveal(file))
  }

  @Test func aFolderIsRevealed() throws {
    let folder = try scratch.dir("docs")
    #expect(revealed(LinkPolicy.action(for: folder)) == folder.path)
  }

  // MARK: defaultApp: documents

  @Test func textImagesAndPDFsOpenWithTheirDefaultApp() throws {
    for name in ["notes.txt", "notes.md", "shot.png", "paper.pdf"] {
      let file = try scratch.file(name)
      LinkPolicy.withTestTypes {
        #expect(LinkPolicy.action(for: file) == .defaultApp(file), "\(name)")
      }
    }
  }

  // MARK: viewer, web, refuse

  @Test func aWindowFileGoesToItsViewer() throws {
    let file = try scratch.file("run.command")
    #expect(LinkPolicy.action(for: file, isViewerFile: { $0 == file }) == .viewer(file))
  }

  @Test func webAndMailAddressesOpen() throws {
    let web = try #require(URL(string: "https://example.com/a"))
    let mail = try #require(URL(string: "mailto:f@example.com"))
    #expect(LinkPolicy.action(for: web) == .web(web))
    #expect(LinkPolicy.action(for: mail) == .web(mail))
  }

  @Test func everyOtherSchemeIsRefused() throws {
    for link in ["ssh://host", "fx-macroscope://open?path=/tmp", "x-apple.systempreferences:", "tel:123"] {
      let url = try #require(URL(string: link))
      #expect(LinkPolicy.action(for: url) == .refuse, "\(link)")
    }
  }

  @Test func aMissingFileIsRefused() {
    let missing = scratch.url.appendingPathComponent("gone.txt")
    #expect(LinkPolicy.action(for: missing) == .refuse)
  }

  /// The path a `.reveal` shows (a folder's URL may carry a trailing slash); nil for any
  /// other action.
  private func revealed(_ action: LinkAction) -> String? {
    if case .reveal(let url) = action { url.path } else { nil }
  }
}
