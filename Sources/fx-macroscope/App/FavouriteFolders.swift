import Foundation
import Observation

/// The Favourites (the human, 22 Nov, backlog `20261118003031`; macs-3, fx-agents-arch's Finder
/// look design, "Column 0, Favourites"): what column 0 lists, kept in the app's settings on
/// this Mac (one list for every window; each window shows the ones it has).
///
/// - **An entry** is a folder's absolute path (a microspace's too), a suite place
///   (`place:macromail`), or an agent (`agent:<microspace path>|<stamp>`).
/// - **In the order you leave them:** added at the end, dragged to reorder; each at most once.
/// - **Only you decide them:** the first launch adds the macrospace, Macromail, the Pacer,
///   the Audit trail, Providers and Resuming once, after the saved folders; a removed one
///   never comes back.
/// - **Providers came later** (item 092509): a list seeded before it gets it once, after
///   the Audit trail (else at the end), and never again.
/// - **So did Resuming** (item 124253; until then a row pinned at the end): a list seeded
///   before it gets it once, at the end, where it was, and never again.
/// - **A retired place is dropped:** Harness workers went on 1 Dec (item 111725, undoing
///   053842), so a list that pinned it loses the entry at launch.
@MainActor @Observable
final class FavouriteFolders {
  static let shared = FavouriteFolders()

  /// The defaults key: an array of entries (the folders' paths, as before, and the rest).
  static let defaultsKey = "favouriteFolders"
  /// The defaults key that says the first launch's places were added.
  static let seededKey = "favouritesSeeded"
  /// The defaults key that says Providers was added, once (item 092509).
  static let providersSeededKey = "favouritesProvidersSeeded"
  /// The defaults key that says Resuming was added, once (item 124253).
  static let resumingSeededKey = "favouritesResumingSeeded"

  /// The defaults key: a dictionary from an entry to the label its favourite shows (104209).
  static let labelsKey = "favouriteLabels"

  /// The places the first launch adds, once.
  static let firstLaunchEntries = ["macrospace", "macromail", "pacer", "audit", "providers", "resuming"]
    .map { placePrefix + $0 }
  static let providersEntry = placePrefix + "providers"
  static let resumingEntry = placePrefix + "resuming"
  /// The places that are gone, dropped from a saved list.
  static let retiredEntries: Set = [placePrefix + "harness-workers"]

  static let placePrefix = "place:"
  static let agentPrefix = "agent:"

  @ObservationIgnored private let defaults: UserDefaults
  /// Every entry, in order.
  private(set) var entries: [String]
  /// The labels favourites show instead of their targets' names (104209); the target is
  /// never touched.
  private(set) var labels: [String: String]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    entries = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    labels = defaults.dictionary(forKey: Self.labelsKey) as? [String: String] ?? [:]
    if entries.contains(where: Self.retiredEntries.contains) {
      entries.removeAll(where: Self.retiredEntries.contains)
      save()
    }
    if !defaults.bool(forKey: Self.seededKey) {
      // The design's default puts the places at the top, above any folders already there.
      let existing = entries
      entries = Self.firstLaunchEntries.filter { !existing.contains($0) } + existing
      defaults.set(true, forKey: Self.seededKey)
      defaults.set(true, forKey: Self.providersSeededKey)
      defaults.set(true, forKey: Self.resumingSeededKey)
      save()
      return
    }
    if !defaults.bool(forKey: Self.providersSeededKey) {
      entries = Self.addingProviders(to: entries)
      defaults.set(true, forKey: Self.providersSeededKey)
      save()
    }
    if !defaults.bool(forKey: Self.resumingSeededKey) {
      if !entries.contains(Self.resumingEntry) { entries.append(Self.resumingEntry) }
      defaults.set(true, forKey: Self.resumingSeededKey)
      save()
    }
  }

  /// `entries` with Providers after the Audit trail, else at the end; as they are when it
  /// is there already.
  static func addingProviders(to entries: [String]) -> [String] {
    guard !entries.contains(providersEntry) else { return entries }
    var result = entries
    let audit = result.firstIndex(of: placePrefix + "audit")
    result.insert(providersEntry, at: audit.map { $0 + 1 } ?? result.endIndex)
    return result
  }

  /// The folders' absolute paths, standardised, in order.
  var paths: [String] { entries.filter { $0.hasPrefix("/") } }

  func contains(_ entry: String) -> Bool { entries.contains(entry) }
  func contains(_ url: URL) -> Bool { contains(Self.entry(url)) }

  func add(_ entry: String) {
    guard !entries.contains(entry) else { return }
    entries.append(entry)
    save()
  }
  func add(_ url: URL) { add(Self.entry(url)) }

  func remove(_ entry: String) {
    guard entries.contains(entry) else { return }
    entries.removeAll { $0 == entry }
    save()
    if labels.removeValue(forKey: entry) != nil { defaults.set(labels, forKey: Self.labelsKey) }
  }
  func remove(_ url: URL) { remove(Self.entry(url)) }

  /// The label `entry`'s favourite shows; nil when it has none.
  func label(for entry: String) -> String? { labels[entry] }

  /// Gives `entry`'s favourite a label: trimmed, one line; an empty one removes it, so the
  /// target's own name shows again. Nothing for an entry that isn't a favourite.
  func setLabel(_ label: String, for entry: String) {
    guard entries.contains(entry) else { return }
    let line = label.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { labels.removeValue(forKey: entry) } else { labels[entry] = trimmed }
    defaults.set(labels, forKey: Self.labelsKey)
  }

  /// Moves `moved` to just before `target`, or to the end with no target (a drag).
  func move(_ moved: [String], before target: String?) {
    let moving = moved.filter(entries.contains)
    guard !moving.isEmpty, target.map({ !moving.contains($0) }) ?? true else { return }
    var rest = entries.filter { !moving.contains($0) }
    let index = target.flatMap { rest.firstIndex(of: $0) } ?? rest.endIndex
    rest.insert(contentsOf: moving, at: index)
    guard rest != entries else { return }
    entries = rest
    save()
  }

  private func save() { defaults.set(entries, forKey: Self.defaultsKey) }

  // MARK: Entries

  static func entry(_ url: URL) -> String { path(url) }
  static func entry(place name: String) -> String { placePrefix + name }
  static func entry(agentIn microspace: URL, stamp: String) -> String {
    agentPrefix + path(microspace) + "|" + stamp
  }

  /// A place entry's name (`macromail`); nil for any other entry.
  static func place(of entry: String) -> String? {
    entry.hasPrefix(placePrefix) ? String(entry.dropFirst(placePrefix.count)) : nil
  }

  /// An agent entry's microspace path and stamp; nil for any other entry.
  static func agent(of entry: String) -> (microspace: String, stamp: String)? {
    guard entry.hasPrefix(agentPrefix) else { return nil }
    let rest = entry.dropFirst(agentPrefix.count)
    guard let bar = rest.lastIndex(of: "|") else { return nil }
    return (String(rest[..<bar]), String(rest[rest.index(after: bar)...]))
  }

  /// A folder's path as an entry keeps it: standardised, no trailing slash.
  static func path(_ url: URL) -> String {
    var path = url.standardizedFileURL.path
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
  }
}
