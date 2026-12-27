import Foundation
import MacroHarness
import Observation

/// The app's one audit anchor (audit log step F; arch/reviewer, 22 Nov): every window checks
/// the same log (one per user), so they share one anchor, here, owned by the `WindowManager`.
///
/// - **Merging:** each window's `AuditSession` holds its own copy and reports each change;
///   the keeper merges it into what it holds (`merged`), so a window that loaded earlier never
///   saves over what another learned: heads by day, the highest seqs, every alarm
/// - **Accepting:** the human's "accept the log as it is now" replaces the anchor
///   (`replace`), and the other windows' sessions start again from it, so their older copies
///   can't bring back the alarms just cleared
/// - **A missing file:** once an anchor has been saved, this Mac's settings say so
///   (`savedKey`, the file's path); a file gone afterwards was deleted, not never made, and
///   `isMissing` says so until a human accepts (`startAgain`); nothing is saved meanwhile, so
///   a relaunch says it again
/// - **A damaged file** is never saved over (it may be the evidence): the checks run in
///   memory, and `problem` says so
@MainActor
@Observable
final class AuditAnchorKeeper {
  /// The settings key holding the path of the anchor file once saved.
  static let savedKey = "auditAnchorSaved"

  /// Where the keeper notes the path of the file it saved: this Mac's settings, or (tests)
  /// memory.
  struct Record {
    var read: @MainActor () -> String?
    var write: @MainActor (String) -> Void

    @MainActor static func settings(_ defaults: UserDefaults = .standard) -> Record {
      Record(
        read: { defaults.string(forKey: AuditAnchorKeeper.savedKey) },
        write: { defaults.set($0, forKey: AuditAnchorKeeper.savedKey) })
    }

    @MainActor static func memory() -> Record {
      @MainActor final class Box { var path: String? }
      let box = Box()
      return Record(read: { box.path }, write: { box.path = $0 })
    }
  }

  let store: AuditAnchorStore
  @ObservationIgnored private let record: Record

  /// The anchor every window starts from, as merged.
  private(set) var anchor = AuditAnchor()
  /// The file was saved once and is gone now.
  private(set) var isMissing = false
  /// The file can't be read (left as it is), or the last save failed.
  private(set) var problem: String?
  @ObservationIgnored private var isDamaged = false

  /// The windows to tell when the anchor is replaced.
  @ObservationIgnored private var listeners: [Listener] = []

  private final class Listener {
    weak var owner: AnyObject?
    let replaced: @MainActor () -> Void
    init(owner: AnyObject, replaced: @escaping @MainActor () -> Void) {
      self.owner = owner
      self.replaced = replaced
    }
  }

  init(store: AuditAnchorStore, record: Record = .settings()) {
    self.store = store
    self.record = record
    refresh()
  }

  /// Reads the file again and merges it in: at launch, and each time an Auditor's view opens.
  func refresh() {
    guard FileManager.default.fileExists(atPath: store.url.path) else {
      isDamaged = false
      if record.read() == store.url.path { isMissing = true }
      return
    }
    do {
      let saved = try store.load()
      isDamaged = false
      if problem != nil { problem = nil }
      anchor = Self.merged(anchor, saved)
    } catch {
      isDamaged = true
      problem =
        "The audit anchor at \(store.url.path) couldn't be read (\(error.localizedDescription)): "
        + "it is left as it is, and the log is checked in memory only."
    }
  }

  /// `owner` (a window's model) is told, through `replaced`, when another window replaces the
  /// anchor; it is forgotten when `owner` goes.
  func listen(_ owner: AnyObject, replaced: @escaping @MainActor () -> Void) {
    listeners.removeAll { $0.owner == nil || $0.owner === owner }
    listeners.append(Listener(owner: owner, replaced: replaced))
  }

  /// A window's session changed its anchor: merge it in and save.
  func merge(_ changed: AuditAnchor) {
    anchor = Self.merged(anchor, changed)
    save()
  }

  /// The human accepted the log in `from`'s window: take its anchor as it is, save it, and
  /// start the other windows' sessions again from it.
  func replace(with accepted: AuditAnchor, from: AnyObject?) {
    anchor = accepted
    save()
    listeners.removeAll { $0.owner == nil }
    for listener in listeners where listener.owner !== from { listener.replaced() }
  }

  /// The human accepts that the file was deleted: save the anchor held, and carry on.
  func startAgain() {
    isMissing = false
    save()
  }

  private func save() {
    guard !isDamaged, !isMissing else { return }
    do {
      try FileManager.default.createDirectory(
        at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try store.save(anchor)
      record.write(store.url.path)
      if problem != nil { problem = nil }
    } catch {
      problem = "The audit anchor couldn't be saved: \(error.localizedDescription)"
    }
  }

  /// `held` and `other` as one: each day's newer head (the same seq with another hash is
  /// raised as a changed hash), the higher seqs, and every alarm of either, each once. Not in
  /// scopekit (whose `AuditAnchor` has no merge yet); built from its public init.
  static func merged(_ held: AuditAnchor, _ other: AuditAnchor) -> AuditAnchor {
    var heads = held.heads
    var alarms = held.alarms
    for (day, head) in other.heads {
      guard let kept = heads[day] else {
        heads[day] = head
        continue
      }
      if kept.seq == head.seq, kept.hash != head.hash {
        let alarm = AuditAlarm.hashChanged(seq: head.seq)
        if !alarms.contains(alarm) { alarms.append(alarm) }
      } else if head.seq > kept.seq {
        heads[day] = head
      }
    }
    for alarm in other.alarms where !alarms.contains(alarm) { alarms.append(alarm) }
    let firstKept = [held.firstKeptSeq, other.firstKeptSeq].compactMap { $0 }.max()
    if let firstKept { heads = heads.filter { $0.value.seq >= firstKept } }
    return AuditAnchor(
      heads: heads, highestSeq: max(held.highestSeq, other.highestSeq),
      firstKeptSeq: firstKept, alarms: alarms)
  }
}
