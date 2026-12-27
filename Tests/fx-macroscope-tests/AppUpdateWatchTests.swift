import AppKit
import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The app's own file replaced while it runs (an install over it): the identity check, the
/// watch's decision, and the picker guard's decisions, none of which needs a panel.
@MainActor
struct AppUpdateWatchTests {
  final class Box { var identity: BinaryIdentity? }

  private func identity(inode: UInt64 = 1, mtime: Int64 = 100) -> BinaryIdentity {
    BinaryIdentity(inode: inode, size: 10, modifiedSeconds: mtime, modifiedNanoseconds: 0)
  }

  private func watch(_ box: Box) -> AppUpdateWatch {
    AppUpdateWatch(executable: URL(fileURLWithPath: "/x/FXMacroscope"), identify: { _ in box.identity })
  }

  // MARK: The identity

  @Test func aFileReadsTheSameUntilAnotherTakesItsPlace() throws {
    let scratch = try ScratchDir()
    let folder = scratch.url
    let file = folder.appendingPathComponent("binary")
    let other = folder.appendingPathComponent("new")
    try Data("one".utf8).write(to: file)
    try Data("two!".utf8).write(to: other)
    let before = try #require(BinaryIdentity.of(file))
    #expect(BinaryIdentity.of(file) == before)
    _ = try FileManager.default.replaceItemAt(file, withItemAt: other)
    let after = try #require(BinaryIdentity.of(file))
    #expect(after != before)
    #expect(BinaryIdentity.of(folder.appendingPathComponent("gone")) == nil)
  }

  // MARK: The decision

  @Test func theDecisionNamesAReplacedFileAndClaimsNothingElse() {
    let a = identity()
    #expect(BinaryChange.decide(launched: a, now: a) == .unchanged)
    #expect(BinaryChange.decide(launched: a, now: identity(inode: 2)) == .replaced)
    #expect(BinaryChange.decide(launched: a, now: identity(mtime: 101)) == .replaced)
    #expect(BinaryChange.decide(launched: a, now: nil) == .unknown)
    #expect(BinaryChange.decide(launched: nil, now: a) == .unknown)
  }

  // MARK: The watch

  @Test func theWatchSeesAReplacementAndKeepsSeeingIt() {
    let box = Box()
    box.identity = identity()
    let watch = watch(box)
    #expect(!watch.check())
    #expect(!watch.isUpdated)
    box.identity = nil  // mid-replace: nothing claimed
    #expect(!watch.check())
    box.identity = identity(inode: 2)
    #expect(watch.check())
    #expect(watch.isUpdated)
    box.identity = identity()  // the old file back: the running process is still the old one
    #expect(watch.check())
  }

  @Test func aWatchWithNothingRecordedAtLaunchNeverClaimsAReplacement() {
    let box = Box()
    let watch = watch(box)  // unreadable at launch
    box.identity = identity()
    #expect(!watch.check())
  }

  @Test func thePickerWordsNameTheUpdateOrAdmitNotKnowingAndSayQuitAndReopen() {
    #expect(AppUpdateWatch.pickerMessage(updated: true).headline == "FXMacroscope has been updated")
    #expect(AppUpdateWatch.pickerMessage(updated: true).detail == "Quit and reopen it to open folders.")
    #expect(AppUpdateWatch.pickerMessage(updated: false).headline.contains("didn’t open"))
    #expect(AppUpdateWatch.pickerMessage(updated: false).detail.contains("reopening"))
  }

  // MARK: The picker guard

  @Test func aPickerNeverShownFailsAndAnAnsweredOneDoesNot() {
    #expect(!FolderPanel.failed(response: .OK, wasShown: true, abandoned: false))
    #expect(!FolderPanel.failed(response: .cancel, wasShown: true, abandoned: false))
    #expect(FolderPanel.failed(response: .cancel, wasShown: false, abandoned: false))
    #expect(FolderPanel.failed(response: .abort, wasShown: false, abandoned: true))
  }

  @Test func aPickerIsGivenUpOnOnlyAfterTheWaitAndOnlyWhenNotShown() {
    #expect(!FolderPanel.giveUp(wasShown: false, elapsed: 1.9))
    #expect(FolderPanel.giveUp(wasShown: false, elapsed: FolderPanel.patience))
    #expect(!FolderPanel.giveUp(wasShown: true, elapsed: 60))
  }
}
