import Darwin
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol

/// One conversation on disk: a directory in a microspace's `.microspace/agents/` or, until
/// the upgrade script has moved it, `.microspace/convos/` (but
/// `z_archive/`), as fx-microharness writes it.
package struct Conversation: Hashable, Sendable {
  package init(
    id: String,
    lastActive: Date?,
    lock: Lock,
    workdir: String? = nil,
    about: About? = nil,
    cwdProposal: String? = nil,
    isStarred: Bool = false,
    home: String? = nil,
    package: String? = nil,
    notice: AgentPackageNotice? = nil
  ) {
    self.home = home
    self.package = package
    self.notice = notice
    self.id = id
    self.lastActive = lastActive
    self.lock = lock
    self.workdir = workdir
    self.about = about
    self.cwdProposal = cwdProposal
    self.isStarred = isStarred
  }

  /// The directory's name: `<stamp>[-<slug>]`, what MICA_CONVERSATION and mail's
  /// `to-conversation` carry.
  package let id: String
  /// When a session last worked on it, from the record (never a file time); nil when the
  /// record says nothing, which sorts last.
  package let lastActive: Date?
  package let lock: Lock
  /// `meta.json`'s `cwd` (fx-microprotocol 1.62.0), read leniently into `Workdir`'s form;
  /// nil when the record has none (an older conversation: the root).
  package var workdir: String? = nil
  /// `meta.json`'s `home` (fx-microprotocol 6.8.0, `docs/agent-home.md`), read leniently
  /// into `Workdir`'s form; nil when absent (the default home) or not in the form.
  package var home: String? = nil
  /// `meta.json`'s `about` (fx-microprotocol 1.94.0's "File sessions"): the file a file
  /// conversation is about; nil for a folder conversation.
  package var about: About? = nil
  /// `meta.json`'s `cwd_proposal.path` (fx-macroharness 1.110.0, "Re-pairing"): the folder
  /// the harness thinks this folder conversation's moved folder is now, by its names only,
  /// so only a proposal (relative to the microspace root, below it). Nil when there is none.
  package var cwdProposal: String? = nil
  /// `meta.json`'s `starred` (fx-microprotocol 6.5.0, `docs/star-agents.md`): the human starred
  /// the agent with `/star`. Absent (or anything but `true`) is not starred.
  package var isStarred = false
  /// The agent's package, `<slug>.agent` (fx-microprotocol 6.11.0, `docs/agent-packages.md`),
  /// its path from the microspace root, as the harness's `conversations` lists it; nil for an
  /// agent in the old store. Its row sits at the package's folder, working or not
  /// (`WorkdirTree.place(package:)`, by the package alone).
  package var package: String? = nil
  /// The package's notice (lost, copy, name clash), as the harness lists it; nil when none.
  /// A copy shares its original's stamp, so it is matched by its package, never its stamp.
  package var notice: AgentPackageNotice? = nil
  /// The stamp the harness lists beside a package agent's id (maha's protocol: the id is
  /// the package's path from the microspace root, `docs/notes.md.agent`); nil for the
  /// old store, whose ids start with their stamp.
  package var listedStamp: String? = nil
  /// The short id the harness lists beside a package agent's id (`short`: the slug when
  /// named, else the stamp's time); nil for the old store, whose ids hold it (macs-11).
  package var listedShort: String? = nil
  /// The slug the harness lists beside a package agent's id; nil when it has none, or for
  /// the old store, whose ids hold it.
  package var listedSlug: String? = nil
  /// The agent's emergency provider as the harness lists it (`emergency`,
  /// `emergency_provider`; em-macs-1): an inactive row's badge and menu item.
  package var emergency = AgentEmergency()
  /// The agent's stop mark as the harness lists it (`stop`, 110258): an inactive row with one
  /// reads Stopped and offers Carry On. Nil when none, or from an older harness.
  package var listedStop: AgentStop? = nil
  /// The agent's state and waiting mail as the harness lists them (`status`, `mail`; the
  /// agent-states design, macs-2): an inactive row's icon and State column. Nil from an older
  /// harness.
  package var listedState = ListedAgentState()
  /// What the agent will start with, as the harness lists it for an agent with no session
  /// (`starts_with`, 054643); nil for the old store, or when the harness sent none.
  package var startsWith: HarnessStartsWith? = nil
  /// The agent stays awake, as the harness lists it (`stay_awake`, item 013528): an inactive
  /// row's mark after its name. False when absent, or from an older harness.
  package var staysAwake = false

  /// A package agent as the harness's `conversations` lists it (macs reads no package
  /// itself): its `id` (the name `start` takes), held elsewhere when another MICA has
  /// it (`pid` 0, which no window claims), and its file, package and notice. A lost file
  /// agent is an orphan, as `about.orphaned` was.
  package init(harness item: HarnessConversation) {
    let about: About? = item.about.flatMap { about in
      guard about.kind == "file", let path = about.path, !path.isEmpty else { return nil }
      return About(path: path, orphaned: about.orphaned || item.lost)
    }
    self.init(
      id: item.id,
      lastActive: item.lastActive, lock: item.activeElsewhere ? .held(pid: 0) : .free,
      about: about, isStarred: item.isStarred, package: item.package,
      notice: item.packageNotice)
    listedStamp = item.stamp.isEmpty ? nil : item.stamp
    // `short` is the id when the harness sent none: no short id of its own.
    listedShort = item.short.isEmpty || item.short == item.id ? nil : item.short
    listedSlug = item.slug.flatMap { $0.isEmpty ? nil : $0 }
    emergency = AgentEmergency(listing: item)
    listedStop = item.stop
    listedState = ListedAgentState(listing: item)
    startsWith = item.startsWith
    staysAwake = item.stayAwake
  }

  /// What a file conversation is about: its file, relative to the microspace root, and
  /// whether the file is gone with nothing matched to it (`orphaned`). `candidates` are the
  /// files the harness's last search found for an orphan (`about.candidates`, at most five,
  /// best first), none of them chosen.
  package struct About: Hashable, Sendable {
    package var path: String
    package var orphaned = false
    package var candidates: [String] = []

    /// `meta.json`'s `about`; nil when absent, of another kind, or without a path.
    package init?(object: Any?) {
      guard let object = object as? [String: Any], object["kind"] as? String == "file",
        let path = object["path"] as? String, !path.isEmpty
      else { return nil }
      self.path = path
      orphaned = object["orphaned"] as? Bool ?? false
      candidates = Self.paths(object["candidates"])
    }

    package init(path: String, orphaned: Bool = false, candidates: [String] = []) {
      self.path = path
      self.orphaned = orphaned
      self.candidates = candidates
    }

    /// A list of microspace-relative paths; anything else in it, and an absolute or
    /// climbing path, is dropped, so a menu never offers a file outside the microspace.
    static func paths(_ value: Any?) -> [String] {
      (value as? [Any] ?? []).compactMap { $0 as? String }.compactMap { text in
        guard let path = Workdir.normalise(text), path != Workdir.root else { return nil }
        return path
      }
    }
  }

  /// A file's conversation, not a folder's.
  package var isFileConversation: Bool { about != nil }

  /// What `mica.lock`'s payload says (fx-microharness 1.63.1): read only, never flocked.
  package enum Lock: Hashable, Sendable {
    /// Absent, empty or not a lock record, or its pid is dead.
    case free
    /// A live pid holds it.
    case held(pid: pid_t)
  }

  /// The id's stamp, `2026-11-04-220652+1100`: unique and unchanged by renames, so the
  /// identity a session's announcement (protocol 2's stamp) is matched on.
  package var stamp: String { listedStamp ?? Self.stamp(of: id) }

  /// The short id to show: the listed one, else the id's; a package agent's id is its path,
  /// so without a listed one it is its listed stamp's time, never the path.
  package var shortID: String {
    listedShort ?? Self.shortID(of: Self.isPackageID(id) ? (listedStamp ?? id) : id)
  }

  /// The slug: the listed one, else the id's (nil for a package agent's path).
  package var slug: String? { listedSlug ?? Self.slug(of: id) }

  /// A package agent's id (its path, `docs/notes.md.agent`) is not cut: it holds no stamp,
  /// and the harness takes it whole wherever it takes a stamp ("its id or stamp").
  package static func stamp(of id: String) -> String {
    isPackageID(id) ? id : String(id.prefix(Self.stampLength))
  }

  /// Whether `id` is a package agent's, the package's path rather than a stamp name.
  package static func isPackageID(_ id: String) -> Bool {
    let suffix = "." + SidebarFiles.packageExtension
    return id.hasSuffix(suffix) || id.hasSuffix(suffix + "/")
  }

  /// The name a package gives its agent (013530): its folder's name less the package
  /// suffix (`apps/engineer.agent` is `engineer`), as maha labels its row. Nil for a path
  /// that names no package.
  package static func packageName(of package: String) -> String? {
    let folder = (package as NSString).lastPathComponent
    let suffixes = [SidebarFileOps.packageSuffix, "." + SidebarFiles.packageExtension]
    guard let suffix = suffixes.first(where: { folder.hasSuffix($0) && folder.count > $0.count })
    else { return nil }
    return String(folder.dropLast(suffix.count))
  }

  /// `YYYY-MM-DD-hhmmss+hhmm`.
  package static let stampLength = 22

  /// The short ID MICA announces and shows (`{CONVO-ID}`): the slug when named, else the
  /// stamp's time, `220652` of `2026-11-04-220652+1100`.
  package static func shortID(of id: String) -> String {
    let slug = id.dropFirst(stampLength + 1)
    if id.count > stampLength + 1, id.dropFirst(stampLength).first == "-" { return String(slug) }
    let stamp = Array(Self.stamp(of: id))
    return stamp.count == stampLength ? String(stamp[11..<17]) : id
  }

  /// The slug a named conversation's directory name ends with, `engineer` of
  /// `2026-11-07-212940+1100-engineer`; nil for one never named.
  package static func slug(of id: String) -> String? {
    guard id.count > stampLength + 1, id.dropFirst(stampLength).first == "-" else { return nil }
    return String(id.dropFirst(stampLength + 1))
  }

  /// The directory's name from what protocol 2 announces: the bare `stamp` and the short
  /// ID beside it (the slug, or the stamp's time when there's none), so a row keeps its
  /// slug when only the announcement is to hand.
  package static func name(stamp: String, shortID: String) -> String {
    shortID == Self.shortID(of: stamp) ? stamp : stamp + "-" + shortID
  }

  /// Whether two conversation names are the same conversation: the same stamp.
  package static func same(_ a: String, _ b: String) -> Bool { stamp(of: a) == stamp(of: b) }
}

/// Reads a microspace's conversations from disk.
package enum ConversationIndex {
  package static let archiveName = "z_archive"

  /// The store's directory names: `agents` is the new one (the agents rename, step 2:
  /// nothing writes it yet), `convos` the old.
  package static let agentsName = "agents"
  package static let convosName = "convos"

  /// The store's directory inside `parent` (a microspace's `.microspace/`, or an
  /// anonymous folder's state dir): the one lookup rule of fx-microprotocol's step 1,
  /// `agents/` if it is a directory, else `convos/` (also when neither exists, so a
  /// store not made yet reads as an old one). Looked up on every call, never cached, so
  /// a store renamed while the app runs is found again by the next listing.
  package static func storeDirectory(in parent: URL, fileManager: FileManager = .default) -> URL {
    let agents = parent.appendingPathComponent(agentsName, isDirectory: true)
    var isDirectory: ObjCBool = false
    if fileManager.fileExists(atPath: agents.path, isDirectory: &isDirectory), isDirectory.boolValue {
      return agents
    }
    return parent.appendingPathComponent(convosName, isDirectory: true)
  }

  /// The conversations directory of a microspace (a plain folder's is elsewhere:
  /// `AnonymousMacroSpace.conversationsDirectory`).
  package static func directory(of microspace: URL, fileManager: FileManager = .default) -> URL {
    storeDirectory(
      in: microspace.appendingPathComponent(".microspace", isDirectory: true),
      fileManager: fileManager)
  }

  /// Every conversation of the microspace but the archived, newest last-active first;
  /// those with no time at all last, by id. A plain folder's are in MICA's state dir.
  /// `isAlive` stands in for `kill(pid, 0)` in tests.
  package static func list(
    in microspace: URL, fileManager: FileManager = .default,
    isAlive: (pid_t) -> Bool = ConversationIndex.isAlive
  ) -> [Conversation] {
    let convos = AnonymousMacroSpace.conversationsDirectory(
      of: microspace, fileManager: fileManager)
    let names = (try? fileManager.contentsOfDirectory(atPath: convos.path)) ?? []
    let directories = names.filter { $0 != archiveName && !$0.hasPrefix(".") && isStampName($0) }
      .map { convos.appendingPathComponent($0) }
      .filter { MacroSpaceFolder.isRealDirectory($0, fileManager: fileManager) }
    let conversations = withoutGhosts(directories, fileManager: fileManager)
      .map { dir in
        Conversation(
          id: dir.lastPathComponent, lastActive: lastActive(of: dir, fileManager: fileManager),
          lock: lock(of: dir, isAlive: isAlive), workdir: workdir(of: dir),
          about: about(of: dir), cwdProposal: cwdProposal(of: dir), isStarred: isStarred(of: dir),
          home: home(of: dir))
      }
    return ordered(conversations)
  }

  /// The old store's conversations (`list`) with the harness's package agents (`packages`)
  /// merged in: a package takes the place of an old-store entry of its stamp (the move to a
  /// package keeps the stamp), and a copy is a row of its own beside its original. Ordered
  /// as `list` is. An old-store entry takes its emergency provider from `emergencies` and its
  /// stop mark from `stops` (the listing's, by stamp; em-macs-1, 110258), as the disk says
  /// nothing of either.
  package static func merged(
    _ store: [Conversation], packages: [Conversation],
    emergencies: [String: AgentEmergency] = [:], stops: [String: AgentStop] = [:],
    states: [String: ListedAgentState] = [:], resuming: Set<String> = []
  ) -> [Conversation] {
    let moved = Set(packages.filter { $0.notice != .copy }.map(\.stamp))
    let kept = store.filter { !moved.contains($0.stamp) }.map { conversation in
      var conversation = conversation
      if let emergency = emergencies[conversation.stamp] { conversation.emergency = emergency }
      if let stop = stops[conversation.stamp] { conversation.listedStop = stop }
      if let state = states[conversation.stamp] { conversation.listedState = state }
      return conversation
    }
    // A conversation the harness is about to resume (queued or starting) has no session yet:
    // its row reads Starting, not Off (104435).
    let starting = Set(resuming.map { Conversation.stamp(of: $0) })
    return ordered(
      (kept + packages).map { conversation in
        guard starting.contains(Conversation.stamp(of: conversation.stamp)) else {
          return conversation
        }
        var conversation = conversation
        conversation.listedState.status = .starting
        return conversation
      })
  }

  /// The emergency provider of each old-store agent in the harness's listing (no `package`),
  /// by stamp; one that names none is left out.
  package static func emergencies(_ items: [HarnessConversation]) -> [String: AgentEmergency] {
    var emergencies: [String: AgentEmergency] = [:]
    for item in items where item.package == nil {
      let emergency = AgentEmergency(listing: item)
      guard emergency != AgentEmergency() else { continue }
      emergencies[item.stamp.isEmpty ? Conversation.stamp(of: item.id) : item.stamp] = emergency
    }
    return emergencies
  }

  /// The stop mark of each old-store agent in the harness's listing (no `package`), by
  /// stamp (110258); one with no mark is left out.
  package static func stops(_ items: [HarnessConversation]) -> [String: AgentStop] {
    var stops: [String: AgentStop] = [:]
    for item in items where item.package == nil {
      guard let stop = item.stop else { continue }
      stops[item.stamp.isEmpty ? Conversation.stamp(of: item.id) : item.stamp] = stop
    }
    return stops
  }

  /// The state and waiting mail of each old-store agent in the harness's listing (no
  /// `package`), by stamp (macs-2); one that lists neither is left out.
  package static func states(_ items: [HarnessConversation]) -> [String: ListedAgentState] {
    var states: [String: ListedAgentState] = [:]
    for item in items where item.package == nil {
      let state = ListedAgentState(listing: item)
      guard state != ListedAgentState() else { continue }
      states[item.stamp.isEmpty ? Conversation.stamp(of: item.id) : item.stamp] = state
    }
    return states
  }

  /// The harness's listing's package agents, as conversations; the old store's (no
  /// `package`) are left to `list`, which reads their home and working directory.
  package static func packages(_ items: [HarnessConversation]) -> [Conversation] {
    items.filter { $0.package != nil }.map(Conversation.init(harness:))
  }

  /// Whether a directory name starts with a stamp, `YYYY-MM-DD-hhmmss+hhmm`, and then
  /// ends or goes on with `-slug`: anything else in the store is not a conversation.
  package static func isStampName(_ name: String) -> Bool {
    let chars = Array(name.utf8)
    guard chars.count >= Conversation.stampLength else { return false }
    if chars.count > Conversation.stampLength, chars[Conversation.stampLength] != UInt8(ascii: "-") {
      return false
    }
    let digit = UInt8(ascii: "0")...UInt8(ascii: "9")
    for (index, char) in chars.prefix(Conversation.stampLength).enumerated() {
      switch index {
      case 4, 7, 10: if char != UInt8(ascii: "-") { return false }
      case 17: if char != UInt8(ascii: "+") && char != UInt8(ascii: "-") { return false }
      default: if !digit.contains(char) { return false }
      }
    }
    return true
  }

  /// The directory in `store` (a conversations directory) of the conversation with this
  /// stamp, under whatever name it has now: a rename appends `-slug`, so a saved full
  /// name goes stale and the stamp doesn't. The ghosts of a rename are dropped; nil when
  /// none has the stamp.
  package static func directory(
    ofStamp stamp: String, in store: URL, fileManager: FileManager = .default
  ) -> URL? {
    let names = (try? fileManager.contentsOfDirectory(atPath: store.path)) ?? []
    let same = names.sorted()
      .filter {
        $0 != archiveName && !$0.hasPrefix(".") && isStampName($0)
          && Conversation.stamp(of: $0) == stamp
      }
      .map { store.appendingPathComponent($0) }
      .filter { MacroSpaceFolder.isRealDirectory($0, fileManager: fileManager) }
    return withoutGhosts(same, fileManager: fileManager).first
  }

  /// The directory a saved conversation name points at in `store`: the entry with its
  /// stamp, else the name itself.
  package static func directory(
    ofSaved name: String, in store: URL, fileManager: FileManager = .default
  ) -> URL {
    directory(ofStamp: Conversation.stamp(of: name), in: store, fileManager: fileManager)
      ?? store.appendingPathComponent(name)
  }

  /// `directories` without the ghosts of a rename: after a rename the old core recreates
  /// the old directory holding only a `claude-session` file, beside the renamed one with
  /// the same stamp. A directory is dropped when its only entries (names starting with
  /// `.` ignored) are `claude-session` and another directory of the same stamp holds
  /// more; two such directories keep each other, and one with no twin stays listed.
  package static func withoutGhosts(
    _ directories: [URL], fileManager: FileManager = .default
  ) -> [URL] {
    var sessionOnly: [URL: Bool] = [:]
    var holders: Set<String> = []
    for dir in directories {
      let entries = ((try? fileManager.contentsOfDirectory(atPath: dir.path)) ?? [])
        .filter { !$0.hasPrefix(".") }
      sessionOnly[dir] = entries == ["claude-session"]
      if !entries.isEmpty, entries != ["claude-session"] {
        holders.insert(Conversation.stamp(of: dir.lastPathComponent))
      }
    }
    return directories.filter { dir in
      !(sessionOnly[dir] == true && holders.contains(Conversation.stamp(of: dir.lastPathComponent)))
    }
  }

  /// Newest last-active first; ties and the timeless by id, newest stamp first.
  package static func ordered(_ conversations: [Conversation]) -> [Conversation] {
    conversations.sorted { a, b in
      switch (a.lastActive, b.lastActive) {
      case let (x?, y?) where x != y: x > y
      case (_?, nil): true
      case (nil, _?): false
      default: a.id > b.id
      }
    }
  }

  // MARK: Last active

  /// `meta.json`'s `last-active` (version 2); else the newest segment's latest entry `at`
  /// or its header's `opened`; else the newest segment's name (UTC); else the stamp. Never
  /// a file's mtime: a pull or a copy changes those.
  package static func lastActive(of dir: URL, fileManager: FileManager = .default) -> Date? {
    if let meta = json(dir.appendingPathComponent("meta.json")),
      let text = meta["last-active"] as? String, let date = parseRFC3339(text)
    {
      return date
    }
    if let segment = newestSegment(in: dir, fileManager: fileManager) {
      if let recorded = latestRecordedTime(in: segment) { return recorded }
      if let named = segmentNameDate(segment.lastPathComponent) { return named }
    }
    return stampDate(dir.lastPathComponent)
  }

  package static func newestSegment(in dir: URL, fileManager: FileManager) -> URL? {
    let segments = dir.appendingPathComponent("segments", isDirectory: true)
    let names = (try? fileManager.contentsOfDirectory(atPath: segments.path)) ?? []
    return names.filter { segmentNameDate($0) != nil }.max()
      .map { segments.appendingPathComponent($0) }
  }

  /// The latest `at` among the segment's last entries, else the header's `opened`. Only
  /// the head and the last `tailBytes` are read: segments are append-only, so the newest
  /// entries are at the end, and a long one can run to megabytes.
  package static func latestRecordedTime(in segment: URL, tailBytes: Int = 65_536) -> Date? {
    guard let handle = try? FileHandle(forReadingFrom: segment) else { return nil }
    defer { try? handle.close() }
    let head = (try? handle.read(upToCount: 4096)) ?? Data()
    let size = (try? handle.seekToEnd()) ?? 0
    let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
    try? handle.seek(toOffset: start)
    var tail = (try? handle.readToEnd()) ?? Data()
    // A tail that starts mid-file starts mid-line: drop the partial first line.
    if start > 0, let newline = tail.firstIndex(of: 0x0A) {
      tail = tail[tail.index(after: newline)...]
    }
    let latest = lines(tail).compactMap { ($0["at"] as? String).flatMap(parseRFC3339) }.max()
    if let latest { return latest }
    guard let header = lines(head).first,
      header["format"] as? String == "mica-conversation-segment"
    else { return nil }
    return (header["opened"] as? String).flatMap(parseRFC3339)
  }

  private static func lines(_ data: Data) -> [[String: Any]] {
    data.split(separator: 0x0A).compactMap {
      (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
    }
  }

  /// `2026-10-30T041200Z.jsonl`, in UTC.
  package static func segmentNameDate(_ name: String) -> Date? {
    guard name.hasSuffix(".jsonl") else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd'T'HHmmss'Z'"
    return formatter.date(from: String(name.dropLast(".jsonl".count)))
  }

  /// A conversation id's stamp, `2026-11-04-220652+1100`, as a date.
  package static func stampDate(_ id: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd-HHmmssZ"
    return formatter.date(from: Conversation.stamp(of: id))
  }

  package static func parseRFC3339(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text)
  }

  // MARK: Working directory

  /// The conversation's working directory from its `meta.json` (`cwd`), as the harness
  /// wrote it; a value not in the form reads as the root, and no value at all is nil.
  package static func workdir(of dir: URL) -> String? {
    guard let meta = json(dir.appendingPathComponent("meta.json")), meta.keys.contains(Workdir.metaKey)
    else { return nil }
    return (meta[Workdir.metaKey] as? String).flatMap(Workdir.normalise) ?? Workdir.root
  }

  /// The conversation's home from its `meta.json` (`home`); nil when it has none (the
  /// default) or a value not in the form.
  package static func home(of dir: URL) -> String? {
    (json(dir.appendingPathComponent("meta.json"))?[homeKey] as? String).flatMap(Workdir.normalise)
  }

  /// `meta.json`'s key for the agent's home.
  package static let homeKey = "home"

  // MARK: Liveness

  /// What the conversation's `mica.lock` payload says, read without taking the flock.
  package static func lock(of dir: URL, isAlive: (pid_t) -> Bool = isAlive) -> Conversation.Lock {
    let file = dir.appendingPathComponent("mica.lock")
    guard let data = try? Data(contentsOf: file),
      !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
    else { return .free }
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      object["format"] as? String == "mica-conversation-lock",
      let pid = (object["pid"] as? NSNumber)?.int32Value
    else { return .free }
    return isAlive(pid) ? .held(pid: pid) : .free
  }

  /// `kill(pid, 0)`: the process exists (EPERM means it does, but isn't ours to signal).
  package static func isAlive(_ pid: pid_t) -> Bool {
    guard pid > 0 else { return false }
    return kill(pid, 0) == 0 || errno == EPERM
  }

  /// `meta.json`'s `cwd_proposal` (`{path, at}`): the folder a moved folder conversation may
  /// have become; nil when absent, the root, or not a path below the root.
  package static func cwdProposal(of dir: URL) -> String? {
    guard let proposal = json(dir.appendingPathComponent("meta.json"))?["cwd_proposal"]
        as? [String: Any],
      let path = (proposal["path"] as? String).flatMap(Workdir.normalise), path != Workdir.root
    else { return nil }
    return path
  }

  /// `meta.json`'s `starred`: true only when it says `true` (the harness never writes
  /// `false`, and an absent key is not starred).
  package static func isStarred(of dir: URL) -> Bool {
    json(dir.appendingPathComponent("meta.json"))?["starred"] as? Bool == true
  }

  /// `meta.json`'s `name`, `starter` and `role`: what Rename… prefills and whether it warns
  /// of the old address. Empty when there's no record.
  package static func naming(of dir: URL) -> ConversationNaming {
    guard let meta = json(dir.appendingPathComponent("meta.json")) else { return ConversationNaming() }
    return ConversationNaming(
      name: meta["name"] as? String, starter: meta["starter"] as? String,
      role: meta["role"] as? String)
  }

  /// `meta.json`'s `about`: what a file conversation is about.
  package static func about(of dir: URL) -> Conversation.About? {
    Conversation.About(object: json(dir.appendingPathComponent("meta.json"))?["about"])
  }

  private static func json(_ file: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}
