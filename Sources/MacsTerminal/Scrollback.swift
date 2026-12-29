import Foundation

/// How much history a terminal pane keeps above the visible screen, in lines.
/// SwiftTerm's own default is 500; MACS keeps 5,000 (115728; it was 10,000 from v1.117.0,
/// Terminal.app's default, and 50,000 before), because every pane and agent shell holds its
/// own and the memory adds up. Older lines are trimmed as new ones arrive.
package enum Scrollback {
  /// Lines of history per pane. SwiftTerm's CircularList pre-allocates its slot array,
  /// so this costs about 40 KB of pointers per pane up front, plus each line's cells as
  /// they fill (`ScrollbackTests` measures a full one).
  static let lines = 5_000
}

// 111103 measure run 3: one-file change, remove after the measure
