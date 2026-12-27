import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import MacsModel

/// Agent packages (fx-agents-arch's agent packages design, phase 1): the harness lists
/// them, macs merges them with the old store, a copy is a row of its own, and a package
/// hides behind its file in navigation.
struct PackageAgentTests {
  private static let stamp = "2026-11-27-100000+1100"
  private static let location = "/tmp/macrospace/space"

  private static func item(
    _ id: String? = nil, package: String? = "notes.md.agent", lost: Bool = false,
    copy: Bool = false, clash: Bool = false, path: String = "notes.md",
    activeElsewhere: Bool = false, short: String? = nil, slug: String? = nil, file: Bool = true
  ) -> HarnessConversation {
    HarnessConversation(
      // maha's protocol: a package agent's id is the package's path, its stamp beside it.
      location: location, id: id ?? package ?? stamp, stamp: stamp, short: short, slug: slug,
      activeElsewhere: activeElsewhere,
      about: file ? HarnessConversation.About(kind: "file", path: path) : nil, package: package,
      lost: lost, copy: copy, clash: clash)
  }

  @Test func aListedPackageAgentKeepsItsIdFileAndNotice() {
    let conversation = Conversation(harness: Self.item("\(Self.stamp)-notes", lost: true))
    #expect(conversation.id == "\(Self.stamp)-notes", "keyed by the listing's id")
    #expect(conversation.stamp == Self.stamp)
    #expect(conversation.package == "notes.md.agent")
    #expect(conversation.notice == .lost)
    #expect(conversation.about?.path == "notes.md")
    #expect(conversation.about?.orphaned == true, "a lost file agent is an orphan")
    #expect(conversation.lock == .free)
    #expect(Conversation(harness: Self.item(activeElsewhere: true)).lock == .held(pid: 0))
  }

  @MainActor @Test func aPackageAgentGoesByItsListedStampNotItsPathId() throws {
    let deep = Conversation(harness: Self.item(package: "docs/design/notes.md.agent"))
    #expect(deep.id == "docs/design/notes.md.agent", "start takes the id")
    #expect(deep.stamp == Self.stamp)
    #expect(Conversation.stamp(of: deep.id) == deep.id, "a path id is sent whole, never cut")
    #expect(Conversation.stamp(of: "\(Self.stamp)-notes") == Self.stamp)

    // The running session (announced by stamp) and the listing (by path) are one row.
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let running = try #require(store.addSession(to: microspace.id, conversation: deep.id))
    store.recordConversation(running.id, conversation: Self.stamp, stamp: Self.stamp)
    store.reconcile(microspace.id, with: [deep])
    let rows = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    #expect(rows.count == 1, "no second, inactive row from the listing")
    #expect(rows.first?.id == running.id)
    #expect(rows.first?.stamp == Self.stamp)

    // Inactive, the listing's row keeps its path id and its true stamp.
    let other = MicroSpaceStore()
    other.openMicroSpace(microspace)
    other.reconcile(microspace.id, with: [deep])
    let row = try #require(other.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.conversationID == deep.id)
    #expect(row.stamp == Self.stamp)
  }

  /// macs-11: an inactive package agent's row is named by the short id and slug listed
  /// beside its path id, as `comms`, not the stamp's time; unnamed, its package folder's name.
  @MainActor @Test func anInactivePackageAgentIsNamedByItsListedSlug() throws {
    let named = Conversation(
      harness: Self.item(package: "comms.agent", short: "comms", slug: "comms"))
    #expect(named.shortID == "comms")
    #expect(named.slug == "comms")
    let unnamed = Conversation(harness: Self.item(package: "comms.agent"))
    #expect(unnamed.shortID == "100000", "no short id listed: the stamp's time, not the path")
    #expect(unnamed.slug == nil)

    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    store.reconcile(microspace.id, with: [named])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.title == "comms")
    #expect(row.conversationShortID == "comms")
    #expect(row.conversationSlug == "comms")

    let plain = MicroSpaceStore()
    plain.openMicroSpace(microspace)
    plain.reconcile(microspace.id, with: [unnamed])
    let bare = try #require(plain.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(bare.title == "comms", "named for its package folder")
    #expect(bare.conversationSlug == nil)
  }

  /// 013530: a new folder agent's row is named by its package (`engineer.agent`) from the
  /// start, before its `agent.json` holds a name or MICA announces a short id: never the
  /// stamp's time, the placeholder MICA first named it, or "Agent N". A file agent's
  /// package is named for its file, so it keeps its short id.
  @MainActor @Test func aNewFolderAgentIsNamedByItsPackageFromTheStart() throws {
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    let folderAgent = HarnessConversation(
      location: Self.location, id: "apps/engineer.agent", stamp: Self.stamp,
      package: "apps/engineer.agent")

    // Listed before it has a name: the package's name, not the stamp's time.
    let listed = MicroSpaceStore()
    listed.openMicroSpace(microspace)
    listed.reconcile(microspace.id, with: [Conversation(harness: folderAgent)])
    let row = try #require(listed.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.title == "engineer")

    // Started here: the summary's package names it, not the placeholder MICA announced.
    let started = MicroSpaceStore()
    started.openMicroSpace(microspace)
    let new = try #require(started.addSession(to: microspace.id))
    started.recordConversation(new.id, conversation: "agent-100000", stamp: Self.stamp)
    started.recordPackage(new.id, package: "apps/engineer.agent/", notice: nil)
    #expect(started.session(new.id)?.title == "engineer")
    started.renameSession(new.id, to: "lead")
    #expect(started.session(new.id)?.title == "lead", "a rename still wins")

    // A running file agent is named for its package folder too (macs-1: no short-id fallback).
    let file = try #require(started.addSession(to: microspace.id))
    started.recordConversation(file.id, conversation: "100000", stamp: Self.stamp)
    started.recordPackage(file.id, package: "notes.md.agent", notice: nil)
    started.recordAttachedFile(file.id, path: "notes.md")
    #expect(started.session(file.id)?.title == "notes.md")

    // A clash or a copy is named for its package folder, the notice saying which it is.
    for notice in [AgentPackageNotice.clash, .copy] {
      let twin = try #require(started.addSession(to: microspace.id))
      started.recordConversation(twin.id, conversation: "100000", stamp: Self.stamp)
      started.recordPackage(twin.id, package: "docs/engineer.agent", notice: notice)
      #expect(started.session(twin.id)?.title == notice.displayName(of: "engineer"))
    }

    #expect(Conversation.packageName(of: "engineer.agent") == "engineer")
    #expect(Conversation.packageName(of: "docs/") == nil, "no package, no name")
    #expect(Conversation.packageName(of: ".agent") == nil)
  }

  /// 142507, turned round by the design (macs-1; miha-1 makes `new-agent`, never the
  /// `agent-HHMMSS` placeholder): the package folder is the name, whatever it says, and a
  /// row with no package says `new-agent`, never a number.
  @MainActor @Test func theFolderIsTheName() throws {
    #expect(Conversation.packageName(of: "new-agent.agent") == "new-agent")
    #expect(Conversation.packageName(of: "apps/new-agent-2.agent/") == "new-agent-2")
    #expect(Conversation.packageName(of: "agent-smith.agent") == "agent-smith")

    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    let store = MicroSpaceStore()
    store.openMicroSpace(microspace)
    let new = try #require(store.addSession(to: microspace.id))
    #expect(store.session(new.id)?.title == Session.newAgentName, "no package yet")
    store.recordPackage(new.id, package: "new-agent.agent", notice: nil)
    #expect(store.session(new.id)?.title == "new-agent")
  }

  /// What an inactive agent starts with (054643): the listing's word, on its row; a
  /// running row isn't given it (the live line is MICA's).
  @MainActor @Test func anInactiveRowTakesWhatItStartsWithFromTheListing() throws {
    let starts = HarnessStartsWith(provider: "claude-code", model: "opus", tier: "large")
    var listed = Self.item(package: "plan.agent")
    listed.startsWith = starts
    let conversation = Conversation(harness: listed)
    #expect(conversation.startsWith == starts)

    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    let store = MicroSpaceStore()
    store.openMicroSpace(microspace)
    store.reconcile(microspace.id, with: [conversation])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.startsWith == starts, "inactive: the listing's word")
    store.reconcile(microspace.id, with: [Conversation(harness: Self.item(package: "plan.agent"))])
    #expect(store.session(row.id)?.startsWith == nil, "none listed: none, never a stale one")

    let other = MicroSpaceStore()
    other.openMicroSpace(microspace)
    let running = try #require(other.addSession(to: microspace.id, conversation: conversation.id))
    other.recordConversation(running.id, conversation: Self.stamp, stamp: Self.stamp)
    other.reconcile(microspace.id, with: [conversation])
    #expect(other.session(running.id)?.startsWith == nil, "running: not the listing's")
  }

  @Test func onlyPackageAgentsAreTakenFromTheListing() {
    let packages = ConversationIndex.packages([Self.item(), Self.item(package: nil)])
    #expect(packages.count == 1)
    #expect(packages.first?.package == "notes.md.agent")
  }

  @Test func aPackageReplacesItsOldStoreEntryAndACopyStandsBesideIt() {
    let old = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    let other = Conversation(id: "2026-11-26-090000+1100", lastActive: nil, lock: .free)
    let moved = Conversation(harness: Self.item())
    let copy = Conversation(harness: Self.item(package: "copy.md.agent", copy: true))

    let merged = ConversationIndex.merged([old, other], packages: [moved])
    #expect(merged.count == 2)
    #expect(merged.contains { $0.stamp == Self.stamp && $0.package == "notes.md.agent" })
    #expect(!merged.contains { $0.stamp == Self.stamp && $0.package == nil })

    // A copy has its original's stamp, but moves nothing out.
    let withCopy = ConversationIndex.merged([old, other], packages: [copy])
    #expect(withCopy.count == 3)
    #expect(withCopy.contains { $0.stamp == Self.stamp && $0.package == nil })
  }

  @MainActor @Test func aCopyIsARowOfItsOwnMatchedByItsPackage() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let original = Conversation(harness: Self.item())
    let copy = Conversation(harness: Self.item(package: "copy.md.agent", copy: true, path: "copy.md"))

    store.reconcile(microspace.id, with: [original, copy])
    var rows = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    #expect(rows.count == 2, "the copy doesn't take its original's row")
    let copyRow = try #require(rows.first { $0.packageNotice == .copy })
    #expect(copyRow.package == "copy.md.agent")
    #expect(rows.contains { $0.packageNotice == nil && $0.package == "notes.md.agent" })

    // Read again, each keeps its own row.
    store.reconcile(microspace.id, with: [copy, original])
    rows = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    #expect(rows.count == 2)
    #expect(rows.contains { $0.id == copyRow.id && $0.packageNotice == .copy })
  }

  @MainActor @Test func aRowsTitleCarriesItsNoticeAndASummaryUpdatesIt() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    store.reconcile(microspace.id, with: [Conversation(harness: Self.item(clash: true))])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.packageNotice == .clash)
    let plain = "notes.md"
    #expect(row.title == AgentPackageNotice.clash.displayName(of: plain))

    store.recordPackage(row.id, package: "renamed.md.agent", notice: nil)
    let updated = try #require(store.session(row.id))
    #expect(updated.package == "renamed.md.agent")
    #expect(updated.packageNotice == nil)
    #expect(updated.title == "renamed.md")
  }

  /// 135947: a running agent was renamed (`/rename-agent` moves its package folder, and the
  /// session's summary says nothing); the listing the panel asks next names the new path.
  @MainActor private func runningRow(package: String) throws -> (MicroSpaceStore, MicroSpace, Session) {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let row = try #require(store.addSession(to: microspace.id))
    store.recordConversation(row.id, conversation: "agent-100000", stamp: Self.stamp)
    store.recordPackage(row.id, package: package, notice: nil)
    return (store, microspace, row)
  }

  @MainActor @Test func aRenamedRunningAgentTakesTheListedPackageAndName() throws {
    let (store, microspace, row) = try runningRow(package: "comms.agent")
    #expect(store.session(row.id)?.title == "comms")
    let asked = store.packageEvents
    store.reconcile(
      microspace.id, with: [Conversation(harness: Self.item(package: "coord-code.agent", file: false))],
      packageListingAsked: asked)
    let renamed = try #require(store.session(row.id))
    #expect(renamed.package == "coord-code.agent")
    #expect(renamed.title == "coord-code", "the panel shows the new name")
    #expect(store.sessions(in: microspace.id).filter { $0.kind == .microAgent }.count == 1)
  }

  @MainActor @Test func aListingAskedBeforeTheSessionsOwnPackageDoesNotUndoIt() throws {
    let (store, microspace, row) = try runningRow(package: "comms.agent")
    let asked = store.packageEvents
    store.recordPackage(row.id, package: "moved/comms.agent", notice: nil)
    store.reconcile(
      microspace.id, with: [Conversation(harness: Self.item(package: "comms.agent"))],
      packageListingAsked: asked)
    #expect(store.session(row.id)?.package == "moved/comms.agent", "the newer summary wins")
  }

  @MainActor @Test func aReadOfTheCachedListingLeavesARunningRowsPackageAlone() throws {
    let (store, microspace, row) = try runningRow(package: "comms.agent")
    store.reconcile(
      microspace.id, with: [Conversation(harness: Self.item(package: "coord-code.agent"))])
    #expect(store.session(row.id)?.package == "comms.agent", "no listing just asked: as before")
  }

  /// 105021: the `agents/` folder holds only packages, so it hides like them.
  @Test func theAgentsFolderIsHiddenLikeItsPackages() {
    #expect(SidebarFiles.isHiddenPackage(FileEntry(name: "agents", isDirectory: true), archived: false))
    #expect(!SidebarFiles.isHiddenPackage(FileEntry(name: "agents", isDirectory: false), archived: false))
    #expect(!SidebarFiles.isHiddenPackage(FileEntry(name: "agents", isDirectory: true), archived: true))
    #expect(!SidebarFiles.isHiddenPackage(FileEntry(name: "agents-old", isDirectory: true), archived: false))
  }

  @Test func aPackageHidesBehindItsFileUnlessArchived() {
    let package = FileEntry(name: "notes.md.agent", isDirectory: true)
    #expect(SidebarFiles.isHiddenPackage(package, archived: false))
    #expect(!SidebarFiles.isHiddenPackage(package, archived: true), "archived, it shows")
    #expect(!SidebarFiles.isHiddenPackage(FileEntry(name: "notes.md.agent", isDirectory: false), archived: false))
    #expect(!SidebarFiles.isHiddenPackage(FileEntry(name: ".agent", isDirectory: true), archived: false))
  }

  @MainActor @Test func anOpenedPackageFindsItsOwnRowNotItsOriginals() throws {
    let store = MicroSpaceStore()
    let root = URL(fileURLWithPath: Self.location)
    let microspace = MicroSpace(url: root)
    store.openMicroSpace(microspace)
    store.reconcile(
      microspace.id,
      with: [
        Conversation(harness: Self.item()),
        Conversation(harness: Self.item(package: "copy.md.agent", copy: true, path: "copy.md")),
      ])
    let rows = store.sessions(in: microspace.id)

    let copy = root.appendingPathComponent("copy.md.agent")
    #expect(AgentPackageOpen.isPackage(copy))
    let row = try #require(AgentPackageOpen.row(for: copy, root: root, in: rows))
    #expect(row.packageNotice == .copy, "a copy opens at the copy, not at its original")
    let original = AgentPackageOpen.row(
      for: root.appendingPathComponent("notes.md.agent/"), root: root, in: rows)
    #expect(original?.package == "notes.md.agent")
    #expect(AgentPackageOpen.row(for: root.appendingPathComponent("gone.agent"), root: root, in: rows) == nil)
    #expect(!AgentPackageOpen.isPackage(root.appendingPathComponent("notes.md")))
  }
}
