import Foundation
import MacroHarness
import MacsShared
import MacsSharedCore
import MacsTerminal
import MicroProtocol

/// The greyed lines at the top of a transcript row's right-click menu (the human, 29 Nov,
/// backlog `20261129012430`: "I really don't love hovering"; they replace the 0.7 s hover
/// tip, as the phone's long-press menu title did):
///
/// - **When it happened, and the turn's usage:** scopekit's `TurnUsage.menuTitle(at:hover:in:)`,
///   the title FXIsoscope's long-press menu shares: the entry's time with its weekday
///   (`2026-11-29 09:24:14+08:00 (Sun)`), then, on a turn's last row, the row's `hover`
///   (scopekit's `TranscriptRow.hover`) without its end time when that is the row's own second;
///   live and reloaded rows alike
/// - **The shell** a command ran in, by its name (`HarnessShell.shownName`: its label, else
///   its derived name, `sandboxed-2`), read when the menu opens, so a shell renamed since says its new name
///
/// None for a divider.
enum StaticRowInfo {
  static func lines(
    of row: TranscriptRow, at: Date?, timeZone: TimeZone = .current, label: (String) -> String?
  ) -> [String] {
    if case .divider = row.kind { return [] }
    let title = TurnUsage.menuTitle(at: at, hover: row.hover, in: timeZone)
    let titleLines = title.map { $0.split(separator: "\n").map(String.init) } ?? []
    let shell = row.shell.map { "shell \(HarnessShell.shownName($0, label: label($0)))" }
    return titleLines + [shell].compactMap { $0 }
  }
}
