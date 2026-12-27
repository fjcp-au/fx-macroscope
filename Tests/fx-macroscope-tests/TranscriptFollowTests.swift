import CoreGraphics
import Testing

@testable import fx_macroscope

/// The transcript follows its live end, or holds where the human scrolled it (the human, 8 Nov):
/// the at-bottom probe, and the capsule's words and count. The held-or-following decision
/// is the static transcript's (`TranscriptListGeometry`, in `TranscriptListModelTests`); the
/// SwiftUI list's held-state cases went with that list (macs-5, 23 Nov).
struct TranscriptFollowTests {
  /// A 400-high viewport onto `content`, scrolled to `offset`.
  private func probe(
    _ offset: CGFloat, content: CGFloat = 2000, container: CGFloat = 400, inset: CGFloat = 0
  ) -> TranscriptFollow.Probe {
    TranscriptFollow.probe(
      offset: offset, containerHeight: container, contentHeight: content, bottomInset: inset)
  }

  @Test func atTheBottomItFollows() {
    #expect(probe(1600).atBottom)
    #expect(probe(1590).atBottom, "within the slack")
    #expect(!probe(1500).atBottom)
    #expect(probe(0, content: 300).atBottom, "a short transcript is all at the bottom")
  }

  @Test func atTheBottomWithTheComposersBarBelow() {
    #expect(probe(1031, content: 1201, container: 170, inset: 30).atBottom)
    #expect(probe(1600, container: 400, inset: 80).atBottom, "a tall bar too")
    #expect(!probe(1500, container: 400, inset: 80).atBottom)
  }

  @Test func atTheBottomUnderTheWindowsToolbar() {
    // Insets 52 above and 30 below, container 318, offset 831 at the very end of 1201
    // (the human, 9 Nov: this once read 52 short of the bottom).
    func at(_ offset: CGFloat) -> Bool {
      TranscriptFollow.probe(
        offset: offset, containerHeight: 318, contentHeight: 1201, bottomInset: 30,
        topInset: 52
      ).atBottom
    }
    #expect(at(831))
    #expect(at(845), "past it, in the bounce")
    #expect(at(815), "within a line")
    #expect(!at(700))
  }

  @Test func oneCapsuleItsWordsFollowTheCount() {
    #expect(TranscriptFollow.capsuleTitle(new: 0) == "Jump to Latest")
    #expect(TranscriptFollow.capsuleTitle(new: 16) == "16 new")
  }

  @Test func jumpToLatestCountsWhatArrivedSinceTheHold() {
    #expect(TranscriptFollow.newCount([1, 2, 3, 4, 5], after: 3) == 2)
    #expect(TranscriptFollow.newCount([1, 2, 3], after: 3) == 0)
    #expect(TranscriptFollow.newCount([1, 2, 3], after: nil) == 0)
    #expect(TranscriptFollow.newCount([7, 8, 9], after: 3) == 3, "the cap trimmed the old ones")
    // Show Earlier's replay arrives above the last seen entry, with higher ids.
    #expect(TranscriptFollow.newCount([20, 21, 22, 3], after: 3) == 0)
    #expect(TranscriptFollow.newCount([20, 21, 3, 4], after: 3) == 1)
  }
}
