import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// `NoFollow`'s walk (061732, fx-agents-arch's `docs/2026-11-29-no-symlinks-by-default-design.md`):
/// an open folder stays the folder it was, and below a start folder no link is followed,
/// macOS's own included. The file actions' cases are in `SidebarFileOpsTests`,
/// `PastedImageTests` and `LayoutFileTests`.
struct NoFollowTests {
  let scratch: ScratchDir

  init() throws {
    scratch = try ScratchDir()
  }

  private func names(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
  }

  /// The design's swap: the folder is moved away after it was opened and a link put in its
  /// place; a file made through the handle lands in the moved folder, never through the link.
  @Test func aFolderSwappedForALinkAfterItWasOpenedIsNotFollowed() throws {
    let b = try scratch.dir("a/b")
    let elsewhere = try scratch.dir("elsewhere")
    let handle = try NoFollow.openDirectory(b, root: scratch.url)
    try FileManager.default.moveItem(at: b, to: scratch.url.appending(path: "a/b-moved"))
    try FileManager.default.createSymbolicLink(at: b, withDestinationURL: elsewhere)
    try NoFollow.createFile(named: "x.txt", in: handle, contents: Data("x".utf8))
    #expect(try names(in: scratch.url.appending(path: "a/b-moved")) == ["x.txt"])
    #expect(try names(in: elsewhere).isEmpty)
  }

  /// With no start folder, macOS's own link on the way (`/var` to `private/var`, where the
  /// temporary folder is) is followed once, and the walk ends in the real folder.
  /// `standardizedFileURL` turned the target back into `/var`, so the walk went round
  /// and refused `/var` (found in the first build of 061732).
  @Test func aSystemLinkOnTheWayIsFollowedOnce() throws {
    let folder = try scratch.dir("a")
    let handle = try NoFollow.openDirectory(folder)
    let real = try #require(realpath(folder.path, nil))
    defer { free(real) }
    #expect(handle.path == String(cString: real))
  }

  /// `/tmp` is macOS's own link (root's, in `/`, which only root can write): followed on
  /// the way to a start folder, refused below one.
  @Test func aSystemLinkBelowTheStartFolderIsRefused() {
    #expect(throws: LinkRefused.self) {
      try NoFollow.openDirectory(URL(fileURLWithPath: "/tmp"), root: URL(fileURLWithPath: "/"))
    }
  }
}
