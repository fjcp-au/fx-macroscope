import AppKit
import MacroHarness
import SwiftUI
import Testing

@testable import fx_macroscope

/// An agent's progress centred in its column header (064013): the SwiftUI header's three
/// slots, by their placement, and the AppKit header's frames once laid out.
@MainActor
@Suite("Column header centring")
struct ColumnHeaderCentringTests {
  // MARK: The three slots

  @Test func aShortNameLeavesTheProgressCentred() {
    let placed = ColumnHeaderSlots.place(
      width: 600, leftMin: 20, leftIdeal: 80, middle: 150, right: 16)
    #expect(placed == .init(leftWidth: 80, middleX: 225, rightX: 576))
  }

  @Test func aLongNameIsCutShortAndTheProgressStaysCentred() {
    let placed = ColumnHeaderSlots.place(
      width: 600, leftMin: 20, leftIdeal: 400, middle: 150, right: 16)
    #expect(placed == .init(leftWidth: 209, middleX: 225, rightX: 576))
  }

  @Test func theNamesLeastWidthPushesTheProgressRight() {
    let placed = ColumnHeaderSlots.place(
      width: 300, leftMin: 120, leftIdeal: 200, middle: 80, right: 16)
    #expect(placed == .init(leftWidth: 120, middleX: 136, rightX: 276))
  }

  @Test func theRightPushesTheProgressLeft() {
    let placed = ColumnHeaderSlots.place(
      width: 400, leftMin: 10, leftIdeal: 40, middle: 250, right: 100)
    #expect(placed == .init(leftWidth: 18, middleX: 34, rightX: 292))
  }

  @Test func noMiddleGivesTheNameTheRoom() {
    let none = ColumnHeaderSlots.place(
      width: 300, leftMin: 20, leftIdeal: 500, middle: nil, right: 16)
    let empty = ColumnHeaderSlots.place(
      width: 300, leftMin: 20, leftIdeal: 500, middle: 0, right: 16)
    #expect(none == .init(leftWidth: 260, middleX: nil, rightX: 276))
    #expect(empty == none)
  }

  @Test func aMiddleWiderThanTheRoomIsHidden() {
    let placed = ColumnHeaderSlots.place(
      width: 150, leftMin: 40, leftIdeal: 100, middle: 80, right: 16)
    #expect(placed == .init(leftWidth: 100, middleX: nil, rightX: 126))
  }

  @Test func aNarrowColumnProposesTheBarAlone() {
    #expect(
      ColumnHeaderSlots.middleProposal(width: 300, leftMin: 20, right: 16)
        == ColumnHeaderLook.progressWidth)
    #expect(ColumnHeaderSlots.middleProposal(width: 600, leftMin: 20, right: 16) == 532)
    #expect(ColumnHeaderSlots.middleProposal(width: 150, leftMin: 40, right: 16) == 62)
  }

  @Test func theNameKeepsItsLeastWidth() {
    #expect(ColumnHeaderSlots.leftLeast(atZero: 30, ideal: 200) == 30 + ColumnHeaderLook.titleLeast)
    #expect(ColumnHeaderSlots.leftLeast(atZero: 30, ideal: 40) == 40)
    #expect(ColumnHeaderSlots.leftLeast(atZero: 0, ideal: 0) == 0)
  }

  // MARK: The SwiftUI progress

  /// The width `ColumnHeaderProgress` takes when proposed `width`.
  private func progressWidth(proposed width: CGFloat) -> CGFloat {
    NSHostingController(rootView: ColumnHeaderProgress(progress: Self.progress))
      .sizeThatFits(in: CGSize(width: width, height: ColumnHeaderLook.height)).width
  }

  @Test func theProgressShowsItsWordsWhenThereIsRoom() {
    #expect(progressWidth(proposed: 400) > ColumnHeaderLook.progressWidth + 6)
  }

  @Test func theProgressShowsTheBarAloneAtTheBarsWidth() {
    #expect(abs(progressWidth(proposed: ColumnHeaderLook.progressWidth) - ColumnHeaderLook.progressWidth) < 1)
  }

  @Test func theProgressShowsNothingInLessThanTheBar() {
    #expect(progressWidth(proposed: 40) == 0)
  }

  @Test func theWordsShowFromTheThreshold() {
    #expect(!ColumnHeaderLook.showsProgressWords(width: 359))
    #expect(ColumnHeaderLook.showsProgressWords(width: 360))
  }

  // MARK: The AppKit header

  private static let progress = HarnessAgentProgress(done: 2, total: 5, label: "steps")

  /// A folder agent's header named `title`, laid out `width` wide.
  private func header(_ title: String, width: CGFloat) -> PaneHeaderView {
    let header = PaneHeaderView {
      .init(title: title, symbol: "sparkles", progress: Self.progress, popOut: {}, home: nil)
    }
    header.frame = NSRect(x: 0, y: 0, width: width, height: ColumnHeaderLook.height)
    // The first pass may cross the threshold and hide the words; the second lays that out.
    header.layoutSubtreeIfNeeded()
    header.layoutSubtreeIfNeeded()
    return header
  }

  /// `view`'s alignment rect in the header's space: what the stack spaces by (a label's
  /// frame reaches a few points past its text).
  private func frame(of view: NSView, in header: PaneHeaderView) -> NSRect {
    header.convert(view.alignmentRect(forFrame: view.frame), from: view.superview)
  }

  @Test func aFolderAgentsShortNameLeavesTheProgressCentred() {
    let header = header("arch/comms", width: 600)
    let group = frame(of: header.progressGroup, in: header)
    #expect(abs(group.midX - 300) < 1)
    #expect(!header.words.isHidden)
    #expect(frame(of: header.title, in: header).maxX + 8 <= group.minX + 0.5)
  }

  @Test func aFolderAgentsLongNameIsCutShortAndTheProgressStaysCentred() {
    let long = String(repeating: "a-very-long-agent-name-", count: 8)
    let header = header(long, width: 600)
    let group = frame(of: header.progressGroup, in: header)
    let title = frame(of: header.title, in: header)
    #expect(abs(group.midX - 300) < 1)
    #expect(title.width > 0)
    #expect(header.title.frame.width < header.title.intrinsicContentSize.width)
    #expect(title.maxX + 8 <= group.minX + 0.5)
  }

  @Test func aNarrowFolderAgentsHeaderShowsTheBarAlone() {
    let header = header("arch/comms", width: 300)
    let group = frame(of: header.progressGroup, in: header)
    #expect(header.words.isHidden)
    #expect(abs(group.width - ColumnHeaderLook.progressWidth) < 1)
    #expect(group.maxX + 8 <= frame(of: header.popOutSlot, in: header).minX + 0.5)
    #expect(header.progressGroup.toolTip == Self.progress.text)
  }
}
