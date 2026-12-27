import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// Re-pairing, the app's part (fx-macroharness 1.110.0's `repair`; the design's step 4):
/// what an orphan's and a folder conversation's record carries, read as it is, and the
/// words for it.
struct RepairingTests {
  let scratch: ScratchDir
  let space: URL

  init() throws {
    scratch = try ScratchDir()
    space = try scratch.dir("space/.microspace/convos").deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private func conversation(_ id: String, meta: String) throws {
    let dir = try scratch.dir("space/.microspace/convos/\(id)")
    try meta.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
  }

  private static let head =
    #"{"format":"mica-conversation-meta","version":2,"core":"micro","last-active":"2026-11-01T09:00:00+11:00""#

  // MARK: The record

  @Test func anOrphansCandidatesAreReadInOrderAndOnlyWhatIsInsideTheMicrospace() throws {
    try conversation(
      "2026-11-01-090000+1100",
      meta: Self.head
        + #","about":{"kind":"file","path":"docs/a.md","orphaned":true,"#
        + #""candidates":["notes/a.md","/etc/passwd","../out.md",7,"docs/old/./a.md","."]}}"#)
    let about = try #require(ConversationIndex.list(in: space).first?.about)
    #expect(about.orphaned)
    #expect(about.candidates == ["notes/a.md", "docs/old/a.md"])
  }

  @Test func aFileWithoutCandidatesHasNone() throws {
    try conversation(
      "2026-11-01-090000+1100",
      meta: Self.head + #","about":{"kind":"file","path":"docs/a.md","orphaned":true}}"#)
    #expect(ConversationIndex.list(in: space).first?.about?.candidates == [])
  }

  @Test func aFolderConversationsProposalIsReadAsAFolderInsideTheMicrospace() throws {
    try conversation(
      "2026-11-01-090000+1100",
      meta: Self.head + #","cwd":"docs","cwd_id":"x","cwd_proposal":{"path":"manual/./docs","at":"t"}}"#)
    try conversation(
      "2026-11-02-090000+1100",
      meta: Self.head + #","cwd_proposal":{"path":"../elsewhere","at":"t"}}"#)
    try conversation(
      "2026-11-03-090000+1100", meta: Self.head + #","cwd_proposal":{"path":".","at":"t"}}"#)
    try conversation("2026-11-04-090000+1100", meta: Self.head + "}")
    let proposals = Dictionary(
      uniqueKeysWithValues: ConversationIndex.list(in: space).map { ($0.id, $0.cwdProposal) })
    #expect(proposals["2026-11-01-090000+1100"] == "manual/docs")
    #expect(proposals["2026-11-02-090000+1100"] == .some(nil), "climbing out: none")
    #expect(proposals["2026-11-03-090000+1100"] == .some(nil), "the root: none")
    #expect(proposals["2026-11-04-090000+1100"] == .some(nil), "absent: none")
  }

  @MainActor @Test func aRowCarriesItsConversationsProposalAndLosesItWithTheRecord() {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(microspace)
    let id = "2026-11-06-100000+1100"
    store.reconcile(
      microspace.id,
      with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs", cwdProposal: "manual")])
    #expect(store.sessions(in: microspace.id)[0].cwdProposal == "manual")
    store.reconcile(
      microspace.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "manual")])
    #expect(store.sessions(in: microspace.id)[0].cwdProposal == nil)
  }

  // MARK: The words

  @Test func anOrphansPaneSaysHowManyFilesLookLikeIt() {
    #expect(RepairWords.orphan(candidates: 0) == "The file isn't there, and nothing looks like it.")
    #expect(RepairWords.orphan(candidates: 1) == "The file isn't there. 1 file looks like it.")
    #expect(RepairWords.orphan(candidates: 5) == "The file isn't there. 5 files look like it.")
    #expect(
      RepairWords.orphanComposerNote(candidates: 0)
        != RepairWords.orphanComposerNote(candidates: 2))
  }

  @Test func aProposalAndAMissingFolderNameTheFolderTheWayTheAppShowsIt() {
    #expect(RepairWords.proposal(path: "manual/docs") == "The folder may have moved to $/manual/docs/")
    #expect(RepairWords.folderMissing(workdir: "docs") == "Its folder $/docs/ isn't there.")
  }

  @Test func aLiveSessionsRefusalSaysSoAndOffersLookingAgainWhenItHasEnded() {
    let words = RepairWords.refusal(reason: "held-elsewhere", message: "held", folder: false)
    #expect(words.contains("A session is using this agent now"))
    #expect(words.contains("Look again when it has ended"))
    #expect(!RepairWords.refusalChangesRecord(reason: "held-elsewhere"))
  }

  @Test func theReasonsAreComparedAsStringsAndAnUnknownOneShowsTheHarnessMessage() {
    #expect(RepairWords.refusal(reason: "not-an-orphan", message: "m", folder: true).contains("folder"))
    #expect(RepairWords.refusal(reason: "not-an-orphan", message: "m", folder: false).contains("file"))
    #expect(RepairWords.refusal(reason: "no-match", message: "m", folder: true).contains("folder"))
    #expect(RepairWords.refusal(reason: "several-matches", message: "m", folder: false).contains("pick one"))
    #expect(RepairWords.refusal(reason: "a-new-code", message: "the harness's words", folder: false) == "the harness's words")
    #expect(RepairWords.refusal(reason: nil, message: "the harness's words", folder: true) == "the harness's words")
    for reason in ["proposed", "several-matches", "search-limit", "no-match", "not-an-orphan"] {
      #expect(RepairWords.refusalChangesRecord(reason: reason), "\(reason) changes the record")
    }
    #expect(!RepairWords.refusalChangesRecord(reason: nil))
    #expect(!RepairWords.refusalChangesRecord(reason: "not-found"))
  }

  @Test func whatPairedSaysNamesTheFileOrTheFolder() {
    #expect(RepairWords.paired(path: "docs/a.md", folder: false) == "The file is now docs/a.md")
    #expect(RepairWords.paired(path: "manual", folder: true) == "The folder is now $/manual/")
  }
}
