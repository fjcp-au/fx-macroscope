import Foundation
import MacsModel

/// Which microspaces to rescan for agent packages when the app comes to the front (115939):
/// the ones whose folders changed since the last rescan, not every one each time.
///
/// - **A folder's times:** the microspace's root, where a new package makes its entry, and
///   the old store's agents folder, one stat more.
/// - **The first call, and one every ten minutes:** all of them, which catches a package
///   moved into a subfolder (a file agent's home), whose folder's time this doesn't see.
/// - **A drop or an agent copy** rescans at once, whatever the times (`rescanPackages(onlyChanged: false)`).
struct RescanBook {
  /// How long between full rescans.
  static let fullEvery: TimeInterval = 600

  /// A microspace's folder times, as last seen.
  struct FolderTimes: Equatable {
    var root: Date?
    var agents: Date?

    /// Read from disk; a folder that can't be read has no time, and so counts as changed.
    static func read(of root: URL, fileManager: FileManager = .default) -> FolderTimes {
      func modified(_ url: URL) -> Date? {
        // By path: a URL caches the resource values it read, and would answer with the first time.
        (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
      }
      return FolderTimes(
        root: modified(root),
        agents: modified(AnonymousMacroSpace.conversationsDirectory(of: root, fileManager: fileManager)))
    }
  }

  private(set) var seen: [MicroSpace.ID: FolderTimes] = [:]
  private(set) var lastFull: Date?

  /// The microspaces to rescan now, given each one's folder times; remembers them. Every one
  /// when `all`, or none has been rescanned yet, or the last full rescan was ten minutes ago.
  mutating func due(
    _ times: [(id: MicroSpace.ID, times: FolderTimes)], all: Bool = false, now: Date
  ) -> [MicroSpace.ID] {
    let full = all || lastFull.map { now.timeIntervalSince($0) >= Self.fullEvery } ?? true
    if full { lastFull = now }
    var due: [MicroSpace.ID] = []
    for entry in times {
      let changed = entry.times.root == nil || seen[entry.id] != entry.times
      if full || changed { due.append(entry.id) }
      seen[entry.id] = entry.times
    }
    return due
  }
}
