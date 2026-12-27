import Foundation
import Testing

@testable import MacsModel

/// A refused start (ae-macs-1): MICA's diagnostics before it announces a conversation, and a
/// failing exit, make the refusal's message; anything else is no refusal.
@Suite struct StartRefusalTests {
  @Test func aFailingExitBeforeTheAnnouncementGivesTheErrorLines() {
    var refusal = StartRefusal()
    refusal.diagnostic("error: rule a.md is defined at the user level and the microspace level\n")
    refusal.diagnostic("")
    refusal.diagnostic("hint: fx-microharness --safe-mode starts with no assets")
    refusal.diagnostic("error: MCP server x has no OK")
    #expect(
      refusal.message(exitCode: 1)
        == "rule a.md is defined at the user level and the microspace level\nMCP server x has no OK")
  }

  @Test func withNoErrorLinesEveryLineIsTheMessage() {
    var refusal = StartRefusal()
    refusal.diagnostic("config.toml: bad key")
    refusal.diagnostic("line 3")
    #expect(refusal.message(exitCode: 2) == "config.toml: bad key\nline 3")
  }

  @Test func aCleanOrUnknownExitIsNoRefusal() {
    var refusal = StartRefusal()
    refusal.diagnostic("error: x")
    #expect(refusal.message(exitCode: 0) == nil)
    #expect(refusal.message(exitCode: nil) == nil)
  }

  @Test func nothingSaidIsNoRefusal() {
    #expect(StartRefusal().message(exitCode: 1) == nil)
  }

  @Test func theAnnouncementEndsTheWatch() {
    var refusal = StartRefusal()
    refusal.diagnostic("error: before")
    refusal.announced()
    refusal.diagnostic("error: after")
    #expect(refusal.lines.isEmpty && refusal.started)
    #expect(refusal.message(exitCode: 1) == nil)
  }

  @Test func aFloodKeepsTheLastLines() {
    var refusal = StartRefusal()
    for index in 0..<(StartRefusal.maxLines + 5) { refusal.diagnostic("line \(index)") }
    #expect(refusal.lines.count == StartRefusal.maxLines)
    #expect(refusal.lines.last == "line \(StartRefusal.maxLines + 4)")
  }

  @Test func theNoteAndTheNotificationSayWhatHappened() {
    #expect(StartRefusal.note("x") == "MICA refused to start: x")
    #expect(StartRefusal.notificationBody("x", agent: "reading-news") == "reading-news couldn't start: x")
    #expect(StartRefusal.notificationBody("x", agent: nil) == "couldn't start: x")
  }
}
