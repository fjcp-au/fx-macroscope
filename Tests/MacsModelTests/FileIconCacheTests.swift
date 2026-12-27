import Foundation
import MacsModel
import Testing

/// The list's file icons (macs-3): one load per kind of file, a bundle by its own path.
@MainActor
struct FileIconCacheTests {
  final class Loads { var urls: [URL] = [] }

  private func cache(_ loads: Loads) -> FileIconCache<String> {
    FileIconCache { url in
      loads.urls.append(url)
      return url.lastPathComponent
    }
  }

  @Test func filesOfOneExtensionShareAnIcon() {
    let loads = Loads()
    let icons = cache(loads)
    #expect(icons.icon(for: URL(fileURLWithPath: "/m/a.md"), isFolder: false) == "a.md")
    #expect(icons.icon(for: URL(fileURLWithPath: "/m/b.MD"), isFolder: false) == "a.md", "case aside")
    #expect(loads.urls.count == 1)
    _ = icons.icon(for: URL(fileURLWithPath: "/m/c.swift"), isFolder: false)
    #expect(icons.count == 2)
  }

  @Test func plainFoldersShareOneAndABundleHasItsOwn() {
    #expect(FileIconCache<String>.key(for: URL(fileURLWithPath: "/m/docs"), isFolder: true) == .folder)
    #expect(
      FileIconCache<String>.key(for: URL(fileURLWithPath: "/m/X.app"), isFolder: true)
        == .item(path: "/m/X.app"))
    #expect(FileIconCache<String>.key(for: URL(fileURLWithPath: "/m/Makefile"), isFolder: false) == .file(ext: ""))
  }

  @Test func removeAllLoadsAgain() {
    let loads = Loads()
    let icons = cache(loads)
    _ = icons.icon(for: URL(fileURLWithPath: "/m/a.md"), isFolder: false)
    icons.removeAll()
    _ = icons.icon(for: URL(fileURLWithPath: "/m/a.md"), isFolder: false)
    #expect(loads.urls.count == 2)
  }
}
