import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

struct ConversationIndexTests {
  let scratch: ScratchDir
  let space: URL

  init() throws {
    scratch = try ScratchDir()
    space = try scratch.dir("space/.microspace/convos").deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  @discardableResult
  private func conversation(_ id: String, meta: String? = nil, lock: String? = nil) throws -> URL {
    let dir = try scratch.dir("space/.microspace/convos/\(id)")
    if let meta { try meta.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8) }
    if let lock { try lock.write(to: dir.appendingPathComponent("mica.lock"), atomically: true, encoding: .utf8) }
    return dir
  }

  private func segment(_ conversation: URL, _ name: String, _ lines: [String]) throws {
    let segments = conversation.appendingPathComponent("segments")
    try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
    try (lines.joined(separator: "\n") + "\n").write(
      to: segments.appendingPathComponent(name), atomically: true, encoding: .utf8)
  }

  private static func meta(_ lastActive: String) -> String {
    #"{"format":"mica-conversation-meta","version":2,"core":"micro","last-active":"\#(lastActive)"}"#
  }

  private static let header =
    #"{"format":"mica-conversation-segment","version":1,"opened":"2026-11-02T10:00:00+11:00"}"#

  @Test func everyConversationButTheArchiveIsListedNewestLastActiveFirst() throws {
    try conversation("2026-11-01-090000+1100", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    try conversation("2026-11-02-090000+1100-named", meta: Self.meta("2026-11-06T09:00:00+11:00"))
    try conversation("2026-11-03-090000+1100", meta: Self.meta("2026-11-04T09:00:00+11:00"))
    try conversation("z_archive/2026-10-01-090000+1100")
    let ids = ConversationIndex.list(in: space).map(\.id)
    #expect(ids == ["2026-11-02-090000+1100-named", "2026-11-01-090000+1100", "2026-11-03-090000+1100"])
  }

  @Test func aMicrospaceWithoutConvosHasNone() throws {
    #expect(ConversationIndex.list(in: try scratch.dir("bare")).isEmpty)
  }

  @Test func withoutLastActiveTheNewestSegmentsLatestEntryCounts() throws {
    let dir = try conversation("2026-11-01-090000+1100", meta: #"{"format":"mica-conversation-meta","version":1}"#)
    try segment(dir, "2026-10-31T230000Z.jsonl", [Self.header, #"{"kind":"user","seq":1,"at":"2026-11-01T12:00:00+11:00"}"#])
    try segment(
      dir, "2026-11-01T230000Z.jsonl",
      [
        Self.header, #"{"kind":"user","seq":1,"at":"2026-11-03T12:00:00+11:00"}"#,
        #"{"kind":"assistant","seq":2,"at":"2026-11-03T12:05:00+11:00"}"#,
      ])
    let date = ConversationIndex.lastActive(of: dir)
    #expect(date == ConversationIndex.parseRFC3339("2026-11-03T12:05:00+11:00"))
  }

  @Test func aSegmentWithOnlyItsHeaderCountsAsOpened() throws {
    let dir = try conversation("2026-11-01-090000+1100")
    try segment(dir, "2026-11-01T230000Z.jsonl", [Self.header])
    #expect(ConversationIndex.lastActive(of: dir) == ConversationIndex.parseRFC3339("2026-11-02T10:00:00+11:00"))
  }

  @Test func aLongSegmentIsReadFromItsTail() throws {
    let dir = try conversation("2026-11-01-090000+1100")
    let filler = (0..<2000).map { #"{"kind":"user","seq":\#($0),"at":"2026-11-01T12:00:00+11:00","text":"\#(String(repeating: "x", count: 80))"}"# }
    try segment(dir, "2026-11-01T230000Z.jsonl", [Self.header] + filler + [#"{"kind":"user","seq":9999,"at":"2026-11-07T08:00:00+11:00"}"#])
    #expect(ConversationIndex.lastActive(of: dir) == ConversationIndex.parseRFC3339("2026-11-07T08:00:00+11:00"))
  }

  @Test func otherwiseTheSegmentNameThenTheStamp() throws {
    let named = try conversation("2026-11-01-090000+1100")
    try segment(named, "2026-11-04T010203Z.jsonl", ["not json"])
    #expect(ConversationIndex.lastActive(of: named) == ConversationIndex.parseRFC3339("2026-11-04T01:02:03Z"))
    let bare = try conversation("2026-11-02-093000+1100-old")
    #expect(ConversationIndex.lastActive(of: bare) == ConversationIndex.parseRFC3339("2026-11-02T09:30:00+11:00"))
  }

  @Test func theTimelessSortLastByIdNewestFirst() {
    let a = Conversation(id: "a", lastActive: nil, lock: .free)
    let b = Conversation(id: "b", lastActive: nil, lock: .free)
    let dated = Conversation(id: "0", lastActive: Date(timeIntervalSince1970: 0), lock: .free)
    #expect(ConversationIndex.ordered([a, dated, b]).map(\.id) == ["0", "b", "a"])
  }

  @Test func aLivePidHoldsAConversation() throws {
    let dir = try conversation(
      "c", lock: #"{"format": "mica-conversation-lock", "version": 1, "pid": 4242, "started": "2026-11-06 11:59"}"#)
    #expect(ConversationIndex.lock(of: dir, isAlive: { $0 == 4242 }) == .held(pid: 4242))
    #expect(ConversationIndex.lock(of: dir, isAlive: { _ in false }) == .free)
  }

  @Test(arguments: [nil, "", "\n"])
  func anAbsentOrEmptyPayloadIsFree(payload: String?) throws {
    let dir = try conversation("c", lock: payload)
    #expect(ConversationIndex.lock(of: dir, isAlive: { _ in true }) == .free)
  }

  @Test(arguments: ["12345 2026-11-01", #"{"format":"other","pid":1}"#])
  func anyOtherPayloadIsFree(payload: String) throws {
    let dir = try conversation("c", lock: payload)
    #expect(ConversationIndex.lock(of: dir, isAlive: { _ in true }) == .free)
  }

  @Test func thisProcessIsAliveAndPidZeroIsNot() {
    #expect(ConversationIndex.isAlive(getpid()))
    #expect(!ConversationIndex.isAlive(0))
  }

  @Test func stampsIdentifyAConversationAcrossRenames() {
    #expect(Conversation.stamp(of: "2026-11-04-220652+1100-locking") == "2026-11-04-220652+1100")
    #expect(Conversation.same("2026-11-04-220652+1100", "2026-11-04-220652+1100-renamed"))
    #expect(!Conversation.same("2026-11-04-220652+1100", "2026-11-04-220653+1100"))
  }

  // MARK: The ghosts of a rename

  private func put(_ files: [String], in dir: URL) throws {
    for file in files {
      try "x".write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
  }

  @Test func aSessionOnlyDirectoryIsHiddenBesideItsRenamedTwin() throws {
    let old = try conversation("2026-11-04-220652+1100")
    try put(["claude-session"], in: old)
    let renamed = try conversation("2026-11-04-220652+1100-macs-eng", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    try put(["claude-session"], in: renamed)
    #expect(ConversationIndex.list(in: space).map(\.id) == ["2026-11-04-220652+1100-macs-eng"])
  }

  @Test func aSessionOnlyDirectoryWithNoTwinStaysListed() throws {
    try put(["claude-session"], in: try conversation("2026-11-04-220652+1100"))
    try conversation("2026-11-05-090000+1100", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    #expect(
      Set(ConversationIndex.list(in: space).map(\.id))
        == ["2026-11-04-220652+1100", "2026-11-05-090000+1100"])
  }

  @Test func twoSessionOnlyDirectoriesOfOneStampDoNotHideEachOther() throws {
    try put(["claude-session"], in: try conversation("2026-11-04-220652+1100"))
    try put(["claude-session"], in: try conversation("2026-11-04-220652+1100-named"))
    #expect(ConversationIndex.list(in: space).count == 2)
  }

  @Test func aDotFileInAGhostDoesNotMakeItListed() throws {
    try put(["claude-session", ".DS_Store"], in: try conversation("2026-11-04-220652+1100"))
    try conversation("2026-11-04-220652+1100-named", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    #expect(ConversationIndex.list(in: space).map(\.id) == ["2026-11-04-220652+1100-named"])
  }

  @Test func aDirectoryWithMoreThanTheSessionIsNeverAGhost() throws {
    try put(["claude-session", "mica.lock"], in: try conversation("2026-11-04-220652+1100"))
    try conversation("2026-11-04-220652+1100-named", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    #expect(ConversationIndex.list(in: space).count == 2)
  }

  // MARK: Finding a saved conversation by its stamp

  private var store: URL { space.appendingPathComponent(".microspace/convos") }

  @Test func aSavedNameFromBeforeARenameStillFindsTheHeldLock() throws {
    let renamed = try conversation(
      "2026-11-04-220652+1100-macs-eng", meta: Self.meta("2026-11-05T09:00:00+11:00"),
      lock: #"{"format":"mica-conversation-lock","pid":\#(getpid())}"#)
    let found = ConversationIndex.directory(ofSaved: "2026-11-04-220652+1100", in: store)
    #expect(found.lastPathComponent == renamed.lastPathComponent)
    #expect(ConversationIndex.lock(of: found) == .held(pid: getpid()))
  }

  @Test func aGhostOfARenameIsNotWhereTheLockIs() throws {
    let ghost = try conversation("2026-11-04-220652+1100")
    try put(["claude-session"], in: ghost)
    try conversation(
      "2026-11-04-220652+1100-macs-eng", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    let found = ConversationIndex.directory(ofSaved: "2026-11-04-220652+1100-older", in: store)
    #expect(found.lastPathComponent == "2026-11-04-220652+1100-macs-eng")
  }

  @Test func aSavedNameWithNoMatchIsTakenAsItIs() throws {
    try conversation("2026-11-05-090000+1100")
    #expect(
      ConversationIndex.directory(ofSaved: "2026-11-04-220652+1100-x", in: store).lastPathComponent
        == "2026-11-04-220652+1100-x")
    #expect(ConversationIndex.directory(ofSaved: "dev", in: store).lastPathComponent == "dev")
  }

  @Test func aNameThatIsNotAStampIsNotAConversation() throws {
    try conversation("notes")
    try conversation("2026-11-04-220652+1100x")
    try conversation("2026-11-04-220652+1100", meta: Self.meta("2026-11-05T09:00:00+11:00"))
    #expect(ConversationIndex.list(in: space).map(\.id) == ["2026-11-04-220652+1100"])
    #expect(ConversationIndex.isStampName("2026-11-04-220652+1100-slug"))
    #expect(ConversationIndex.isStampName("2026-11-04-220652-0500"))
    #expect(!ConversationIndex.isStampName("2026-11-04-220652"))
  }
}
