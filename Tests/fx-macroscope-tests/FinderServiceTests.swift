import AppKit
import Foundation
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// Finder's right-click "Open in FXMacroscope" (fx-agents-arch backlog
/// `20261109052623-macs-finder-open-own`): the Service's handler opens each folder on
/// the pasteboard, a file's folder for a file, and nothing for anything else; the
/// Info.plist entry that declares it is pinned, and the build merges it into the
/// bundle. Whether Finder shows it needs the installed app: the human's hand check. The
/// pasteboard tests run outside the sandbox: the sandbox keeps the pasteboard server out.
@MainActor
struct FinderServiceTests {
  let scratch: ScratchDir
  let board = NSPasteboard(
    name: NSPasteboard.Name("fxma-finder-service-tests-\(UUID().uuidString)"))
  private let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  init() throws { scratch = try ScratchDir() }

  private func put(_ urls: [URL]) {
    board.clearContents()
    board.writeObjects(urls.map { $0 as NSURL })
  }

  /// What the handler opened, by path, and the error it reported.
  private func serve() -> (opened: [String], error: String?) {
    var opened: [String] = []
    let service = FinderService { opened.append($0.path) }
    var error: NSString?
    service.openInFXMacroscope(board, userData: nil, error: &error)
    return (opened, error as String?)
  }

  @Test(.pasteboard) func aFolderOpensAsItself() throws {
    let folder = try scratch.dir("work")
    put([folder])
    let result = serve()
    #expect(result.opened == [folder.standardizedFileURL.path])
    #expect(result.error == nil)
  }

  @Test(.pasteboard) func aFileOpensItsFolder() throws {
    let folder = try scratch.dir("work")
    let file = try scratch.file("work/notes.md")
    put([file])
    #expect(serve().opened == [folder.standardizedFileURL.path])
  }

  @Test(.pasteboard) func severalItemsOpenEachFolderOnce() throws {
    let a = try scratch.dir("a")
    let b = try scratch.dir("b")
    put([a, try scratch.file("a/one.txt"), try scratch.file("a/two.txt"), b])
    #expect(serve().opened == [a, b].map(\.standardizedFileURL.path))
  }

  @Test(.pasteboard) func aPathGivenAsTextOpens() throws {
    let folder = try scratch.dir("typed")
    board.clearContents()
    board.setString(folder.path, forType: .string)
    #expect(serve().opened == [folder.standardizedFileURL.path])
  }

  @Test(.pasteboard) func somethingElseOpensNothingAndSaysWhy() {
    board.clearContents()
    board.setString("just some words", forType: .string)
    let words = serve()
    #expect(words.opened.isEmpty)
    #expect(words.error?.contains("folders") == true)
    put([scratch.url.appendingPathComponent("gone")])
    #expect(serve().opened.isEmpty, "a path that doesn't exist")
  }

  /// The handler's selector is the one the Info.plist's NSMessage names.
  @Test func theHandlerAnswersTheDeclaredMessage() {
    let selector = Selector("\(FinderService.message):userData:error:")
    #expect(FinderService.instancesRespond(to: selector))
  }

  /// The entry, as the human placed it: its title, message, port and the
  /// file types it's offered for.
  @Test func theInfoPlistEntryIsPinned() throws {
    let fragment = try plist(repo.appendingPathComponent("scripts/info-services.plist"))
    let services = try #require(fragment["NSServices"] as? [[String: Any]])
    #expect(services.count == 2, "Open in, and Edit in")
    let entry = try #require(services.first)
    #expect((entry["NSMenuItem"] as? [String: String])?["default"] == "Open in FXMacroscope")
    #expect(entry["NSMessage"] as? String == FinderService.message)
    let info = try plist(repo.appendingPathComponent("Support/Info.plist"))
    #expect(entry["NSPortName"] as? String == info["CFBundleName"] as? String)
    let types = try #require(entry["NSSendFileTypes"] as? [String])
    #expect(types.contains("public.directory"))
    #expect(types.contains("public.item"), "a file, meaning its folder")
  }

  /// Edit in FXMacroscope (editor sessions): its title, message and port, offered for
  /// text and for bare data (a `.toml`'s type, often).
  @Test func theEditEntryIsPinned() throws {
    let fragment = try plist(repo.appendingPathComponent("scripts/info-services.plist"))
    let services = try #require(fragment["NSServices"] as? [[String: Any]])
    let entry = try #require(services.last)
    #expect((entry["NSMenuItem"] as? [String: String])?["default"] == "Edit in FXMacroscope")
    #expect(entry["NSMessage"] as? String == FinderService.editMessage)
    #expect(entry["NSPortName"] as? String == "FXMacroscope")
    let types = try #require(entry["NSSendFileTypes"] as? [String])
    #expect(types.contains("public.text"))
    #expect(!types.contains("public.directory"), "folders aren't edited")
    let selector = Selector("\(FinderService.editMessage):userData:error:")
    #expect(FinderService.instancesRespond(to: selector))
  }

  /// What Edit in FXMacroscope edited, by path, and the error it reported.
  private func edit() -> (edited: [String], error: String?) {
    var edited: [String] = []
    let service = FinderService(open: { _ in }, edit: { edited += $0.map(\.path) })
    var error: NSString?
    service.editInFXMacroscope(board, userData: nil, error: &error)
    return (edited, error as String?)
  }

  @Test(.pasteboard) func editTakesFilesOnceEachAndNoFolders() throws {
    let folder = try scratch.dir("work")
    let file = try scratch.file("work/notes.md")
    put([file, folder, file])
    #expect(edit().edited == [file.standardizedFileURL.path])
    put([folder])
    let none = edit()
    #expect(none.edited.isEmpty)
    #expect(none.error?.contains("edits files") == true)
  }

  /// make-app runs scripts/merge-services, which puts the entry in a bundle's plist and
  /// leaves the rest alone (run twice, it still holds one).
  @Test func theBuildMergesTheEntryIntoTheBundle() async throws {
    let makeApp = try String(
      contentsOf: repo.appendingPathComponent("scripts/make-app"), encoding: .utf8)
    #expect(makeApp.contains(#"scripts/merge-services "$stage/Contents/Info.plist""#))
    let target = scratch.url.appendingPathComponent("Info.plist")
    try FileManager.default.copyItem(
      at: repo.appendingPathComponent("Support/Info.plist"), to: target)
    let script = repo.appendingPathComponent("scripts/merge-services").path
    for _ in 0..<2 {
      let result = await ProcessRunner().run(script, [target.path])
      #expect(result.status == 0, "\(result.stderr)")
    }
    let merged = try plist(target)
    #expect((merged["NSServices"] as? [Any])?.count == 2)
    #expect(merged["CFBundleIdentifier"] as? String == "au.fjcp.fx-macroscope1")
  }

  private func plist(_ url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    return try #require(
      try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
  }
}
