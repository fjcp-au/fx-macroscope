import FXLog
import Foundation
import MacroHarness

private let trafficLog = FXLog.Logger(category: "nav-traffic")

/// The harness's tree messages over a minute (092456): how many arrived, how many held the
/// rows already held (and were skipped, so ran no list pass), and which microspaces, levels or
/// the root changed in the rest. Counts and keys only. Logged once a minute, at the first
/// message after it.
struct NavTreeTraffic {
  static let span: Duration = .seconds(60)
  private var since: ContinuousClock.Instant?
  private(set) var arrived = 0
  private(set) var skipped = 0
  private var changed: [String: Int] = [:]

  /// The names of what differs between two trees' rows: "root", a microspace's location, or
  /// a level's key (`level:<key>`).
  static func differences(_ held: NavTreeStore?, _ tree: NavTreeStore) -> [String] {
    guard let held else { return ["first tree"] }
    var names: [String] = []
    if held.root != tree.root { names.append("root") }
    for key in Set(held.microspaces.keys).union(tree.microspaces.keys)
    where held.microspaces[key] != tree.microspaces[key] {
      names.append(key)
    }
    for key in Set(held.levels.keys).union(tree.levels.keys)
    where held.levels[key] != tree.levels[key] {
      names.append("level:\(key)")
    }
    return names
  }

  /// Notes one message: `names` are what changed, none for a tree with the rows held.
  mutating func note(_ names: [String], at when: ContinuousClock.Instant = .now) {
    let since = self.since ?? when
    self.since = since
    arrived += 1
    if names.isEmpty { skipped += 1 }
    for name in names { changed[name, default: 0] += 1 }
    guard since.duration(to: when) >= Self.span else { return }
    let top = changed.sorted { $0.value > $1.value }.prefix(5)
      .map { "\($0.key) x\($0.value)" }.joined(separator: ", ")
    trafficLog.info(
      "tree messages: \(arrived) in the last minute, \(skipped) with the rows held (no pass), \(arrived - skipped) changed (each may start a pass; see the list passes line); changed: \(top.isEmpty ? "none" : top)"
    )
    self = NavTreeTraffic()
  }
}
