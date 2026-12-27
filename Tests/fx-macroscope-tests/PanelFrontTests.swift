import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// `PanelFront`: an agent's tabs, which is in front, and what shows (153923: the columns of
/// the item's row, the conversation's column as the main column and the file's tabs, every
/// other column a `.row` tab).
@MainActor
@Suite("Panel front")
struct PanelFrontTests {
  static let shell = RowColumn.Content.shell(microspace: "ms", stamp: "s", name: "1")
  static let viewer = RowColumn.Content.viewer(microspace: "ms", path: "plan.html")
  let folder = PanelFront.tabs(conversation: true, row: [.conversation, Self.shell, Self.viewer])
  let file = PanelFront.tabs(conversation: true, files: [.viewer, .editor], row: [.conversation, Self.viewer])

  @Test func theTabsFollowTheRow() {
    #expect(folder == [.conversation, .row(1), .row(2)])
    #expect(file == [.conversation, .file(.viewer), .file(.editor), .row(1)])
    #expect(
      PanelFront.tabs(conversation: true, row: [Self.shell, .conversation]) == [.row(0), .conversation],
      "the conversation moved right")
    #expect(PanelFront.tabs(conversation: true) == [.conversation], "no key, no row")
    #expect(PanelFront.tabs(conversation: false, files: [.viewer]) == [.file(.viewer)])
    #expect(
      PanelFront.tabs(conversation: false, files: [.viewer], row: [.conversation, Self.shell])
        == [.file(.viewer)], "asleep: no row")
    #expect(
      PanelFront.tabs(conversation: true, row: [Self.shell]) == [.conversation, .row(0)],
      "a row without the conversation keeps the own tabs first")
  }

  @Test func aRowTabKnowsItsIndex() {
    #expect(PanelTab.row(2).row == 2)
    #expect(PanelTab.conversation.row == nil)
    #expect(!PanelTab.row(0).isFile)
    #expect(PanelTab.file(.viewer).isFile)
  }

  @Test func closingTheFrontRowTabGoesToTheConversation() {
    let left = folder.filter { $0 != .row(2) }
    #expect(PanelFront.front(afterClosing: .row(2), front: .row(2), leaving: left) == .conversation)
    // Not in front: the front stays.
    #expect(PanelFront.front(afterClosing: .row(2), front: .row(1), leaving: left) == .row(1))
  }

  @Test func closingTheFrontFileTabGoesToTheOtherOrTheConversation() {
    let left = file.filter { $0 != .file(.editor) }
    #expect(PanelFront.front(afterClosing: .file(.editor), front: .file(.editor), leaving: left) == .file(.viewer))
    let alone = left.filter { $0 != .file(.viewer) }
    #expect(PanelFront.front(afterClosing: .file(.viewer), front: .file(.viewer), leaving: alone) == .conversation)
  }

  @Test func closingAFileTabNeverFallsToARowTab() {
    let left = PanelFront.tabs(conversation: true, row: [.conversation, .toolCalls])
    #expect(PanelFront.front(afterClosing: .file(.editor), front: .file(.editor), leaving: left) == .conversation)
  }

  @Test func removingARowTabInFrontGoesToTheConversation() {
    let front = PanelFront()
    front.tab = .row(1)
    front.closed(.row(1), leaving: folder.filter { $0 != .row(1) })
    #expect(front.tab == .conversation)
  }

  @Test func withNoConversationTabTheFirstTabTakesTheFront() {
    let asleep: [PanelTab] = [.file(.viewer), .file(.editor)]
    #expect(PanelFront.front(afterClosing: .row(1), front: .row(1), leaving: asleep) == .file(.viewer))
  }

  /// `visible` as `[conversation, right]`.
  private func shows(_ arrangement: PanelArrangement, _ front: PanelTab, rightShown: Bool = true)
    -> [Bool]
  {
    let visible = PanelFront.visible(arrangement: arrangement, front: front, rightShown: rightShown)
    return [visible.conversation, visible.right]
  }

  /// In Tabs a row tab in front (Tool Calls among them) is drawn by the row in the pane's
  /// place: neither side of the pane shows.
  @Test func whatShows() {
    #expect(shows(.tabs, .row(1)) == [false, false])
    #expect(shows(.tabs, .conversation) == [true, false])
    #expect(shows(.tabs, .file(.editor)) == [false, true])
    #expect(shows(.columns, .row(1)) == [true, true])
    #expect(shows(.columns, .conversation, rightShown: false) == [true, false])
  }

  @Test func nextAndPreviousWrap() {
    let front = PanelFront()
    front.step(1, in: folder)
    #expect(front.tab == .row(1))
    front.step(-1, in: folder)
    front.step(-1, in: folder)
    #expect(front.tab == .row(2))
    front.step(1, in: folder)
    #expect(front.tab == .conversation)
    // A front no longer in the bar starts from the first tab.
    #expect(PanelFront.front(stepping: 1, from: .file(.editor), in: folder) == .conversation)
    #expect(PanelFront.front(stepping: 1, from: .conversation, in: []) == .conversation)
  }

  // MARK: Tool Calls (design 133730; a row column since 153923)

  @Test func toolCallsIsARowTab() {
    #expect(
      PanelFront.tabs(conversation: true, files: [.viewer, .editor], row: [.conversation, .toolCalls, Self.shell])
        == [.conversation, .file(.viewer), .file(.editor), .row(1), .row(2)])
  }

  @Test func theToolCallsSideKeepsBothSidesTheirLeast() {
    typealias Pane = FolderPaneView
    #expect(Pane.toolCallsWidth(saved: nil, in: 1000) == Pane.toolCallsDefaultWidth)
    #expect(Pane.toolCallsWidth(saved: 500, in: 1000) == 500)
    #expect(Pane.toolCallsWidth(saved: 50, in: 1000) == Pane.toolCallsLeast)
    // The conversation keeps its least first.
    let roomy = Pane.toolCallsWidth(saved: 900, in: 1000)
    #expect(abs(roomy - (1000 - Pane.conversationLeast)) < 0.001)
    // Too narrow for both: the Tool Calls side still has its least.
    #expect(Pane.toolCallsWidth(saved: nil, in: 300) == Pane.toolCallsLeast)
  }
}
