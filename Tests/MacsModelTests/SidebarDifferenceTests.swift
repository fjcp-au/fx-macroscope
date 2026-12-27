import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import MacsModel

/// 213029: a change to a field the sidebar cannot show starts no sidebar pass, and the field
/// that does start one is named.
struct SidebarDifferenceTests {
  private func session() -> Session {
    Session(id: UUID(), microspaceID: "ws-sidebar-difference", ordinal: 1, createdAt: Date(timeIntervalSince1970: 0))
  }

  @Test func aToolCallStartTimeAloneIsNotShown() {
    let before = session()
    var after = before
    after.toolCall.take(open: true, now: 100)
    #expect(before != after)
    #expect(!after.differsInSidebar(from: before))
  }

  @Test func theOpenCallIsShown() {
    var before = session()
    before.toolCall.take(open: true, now: 100)
    var after = before
    after.toolCall.take(openCall: OpenCall(tool: "release-gate", call: "c1", more: 2))
    #expect(after.differsInSidebar(from: before))
    #expect(after.firstSidebarDifference(from: before) == "toolCall.openCall")
  }

  @Test func contextFiguresUnderTheMaximumAreNotShown() {
    var before = session()
    before.contextTokens = 50_000
    before.contextMaxTokens = 100_000
    var after = before
    after.contextTokens = 60_000
    #expect(!after.differsInSidebar(from: before))
  }

  @Test func theContextWarningTurningOnOrChangingIsShown() {
    var before = session()
    before.contextTokens = 90_000
    before.contextMaxTokens = 100_000
    var on = before
    on.contextTokens = 120_000
    #expect(on.differsInSidebar(from: before), "the warning turns on")
    var moreOn = on
    moreOn.contextTokens = 130_000
    #expect(moreOn.differsInSidebar(from: on), "its figures show in the text")
    #expect(on.differsInSidebar(from: moreOn))
    #expect(before.differsInSidebar(from: on), "the warning turns off")
  }

  @Test func theFieldLogNamesTheField() {
    let before = session()
    var after = before
    after.customTitle = "renamed"
    #expect(after.firstSidebarDifference(from: before) == "customTitle")
  }

  @Test func aSubSecondChangeIsNamed() {
    var before = session()
    before.lastActiveOnDisk = Date(timeIntervalSince1970: 1000)
    var after = before
    after.lastActiveOnDisk = Date(timeIntervalSince1970: 1000.25)
    #expect(after.differsInSidebar(from: before))
    #expect(after.firstSidebarDifference(from: before) == "lastActiveOnDisk")
  }

  @Test func hiddenFieldsAreNeverNamed() {
    let before = session()
    var after = before
    after.lastNotification = "hello"
    after.toolCall.take(open: true, now: 5)
    #expect(after.firstSidebarDifference(from: before) == "other")
  }

  @Test func theContextRuleIsOneFunction() {
    #expect(Session.contextOverMax(tokens: 2, maxTokens: 1))
    #expect(!Session.contextOverMax(tokens: 1, maxTokens: 1))
    #expect(!Session.contextOverMax(tokens: 2, maxTokens: 0))
    #expect(!Session.contextOverMax(tokens: nil, maxTokens: 1))
  }
}
