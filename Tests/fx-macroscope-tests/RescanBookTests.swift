import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// 115939: coming to the front rescans only the microspaces whose folders changed.
struct RescanBookTests {
  let a = MicroSpace(url: URL(fileURLWithPath: "/tmp/rescan-a")).id
  let b = MicroSpace(url: URL(fileURLWithPath: "/tmp/rescan-b")).id
  let start = Date(timeIntervalSince1970: 2_000_000)

  private func times(_ seconds: Double, root: Double? = nil) -> RescanBook.FolderTimes {
    RescanBook.FolderTimes(
      root: Date(timeIntervalSince1970: root ?? seconds),
      agents: Date(timeIntervalSince1970: seconds))
  }

  @Test func theFirstCallRescansEverything() {
    var book = RescanBook()
    let due = book.due([(a, times(1)), (b, times(1))], now: start)
    #expect(Set(due) == [a, b])
  }

  @Test func activatingAgainWithNoChangeRescansNothing() {
    var book = RescanBook()
    _ = book.due([(a, times(1)), (b, times(1))], now: start)
    let due = book.due([(a, times(1)), (b, times(1))], now: start + 30)
    #expect(due.isEmpty)
  }

  @Test func aNewPackageRescansItsMicrospaceAlone() {
    var book = RescanBook()
    _ = book.due([(a, times(1)), (b, times(1))], now: start)
    let due = book.due([(a, times(1)), (b, times(1, root: 5))], now: start + 30)
    #expect(due == [b])
    let again = book.due([(a, times(1)), (b, times(1, root: 5))], now: start + 60)
    #expect(again.isEmpty, "seen once, it is not rescanned again")
  }

  @Test func aFolderThatCantBeReadIsRescanned() {
    var book = RescanBook()
    _ = book.due([(a, times(1))], now: start)
    let unreadable = RescanBook.FolderTimes(root: nil, agents: nil)
    #expect(book.due([(a, unreadable)], now: start + 30) == [a])
  }

  @Test func everythingIsRescannedEveryTenMinutes() {
    var book = RescanBook()
    _ = book.due([(a, times(1)), (b, times(1))], now: start)
    let soon = book.due([(a, times(1)), (b, times(1))], now: start + RescanBook.fullEvery - 1)
    #expect(soon.isEmpty)
    let later = book.due([(a, times(1)), (b, times(1))], now: start + RescanBook.fullEvery)
    #expect(Set(later) == [a, b])
    let after = book.due([(a, times(1)), (b, times(1))], now: start + RescanBook.fullEvery + 30)
    #expect(after.isEmpty, "the ten minutes start again")
  }

  @Test func aDropOrACopyRescansEverythingAtOnce() {
    var book = RescanBook()
    _ = book.due([(a, times(1)), (b, times(1))], now: start)
    let due = book.due([(a, times(1)), (b, times(1))], all: true, now: start + 5)
    #expect(Set(due) == [a, b])
  }

  @Test func theFolderTimesAreReadFromDisk() throws {
    let folder = try ScratchDir()
    let first = RescanBook.FolderTimes.read(of: folder.url)
    #expect(first.root != nil)
    // A new package at the root moves the root's time (set back first, so the move shows).
    let past = Date(timeIntervalSinceNow: -3600)
    try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: folder.url.path)
    let before = RescanBook.FolderTimes.read(of: folder.url)
    try folder.dir("x.agent-test")
    let after = RescanBook.FolderTimes.read(of: folder.url)
    #expect(after.root != before.root)
  }
}
