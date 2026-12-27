import Foundation
import SwiftUI

/// An account's window words as the Pacer and Providers panes show them (umacs-5, backlog
/// 104322, fx-agents-arch's `docs/2026-12-02-macs-column-fixes-design.md`): a line breaks
/// only at a space, so a time such as `11:00+11:00` never splits at its colon in a narrow
/// column. The words themselves are scopekit's, unchanged. Their cell takes the rest of the
/// row, so a time fits on a line at the column's least width.
enum AccountWords {
  /// The word joiner (U+2060): no line break on either side of it, and nothing drawn.
  static let joiner: Character = "\u{2060}"

  /// The string a pane shows for scopekit's words.
  static func shown(_ words: String) -> String { unbreakable(words) }

  /// `text` with a word joiner between the characters of each word, so the text system
  /// breaks its lines at spaces alone; the spaces are kept as they are.
  static func unbreakable(_ text: String) -> String {
    text.split(separator: " ", omittingEmptySubsequences: false)
      .map { word in word.map(String.init).joined(separator: String(joiner)) }
      .joined(separator: " ")
  }
}

/// A window's words in the Pacer pane's Accounts grid: monospaced, orange when limited,
/// broken only at spaces (`AccountWords.shown`), in a cell that takes the rest of the row, so
/// at the column's least width a time still fits on a line (104322).
struct AccountWordsCell: View {
  let words: String
  let isLimited: Bool
  /// Where the tests read the cell's width; nil in the app.
  @Environment(\.accountWordsWidths) private var widths

  var body: some View {
    Text(AccountWords.shown(words))
      .monospaced()
      .foregroundStyle(isLimited ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if let widths {
          GeometryReader { cell in
            let _ = widths.record(cell.size.width)
            Color.clear
          }
        }
      }
  }
}

/// The widths the Pacer pane's account words cells were laid out at, for the tests; the
/// pane records them only when the environment holds one (`accountWordsWidths`).
final class AccountWordsWidths: @unchecked Sendable {
  private(set) var widths: [CGFloat] = []

  func record(_ width: CGFloat) { widths.append(width) }
}

extension EnvironmentValues {
  /// Where the Pacer pane records its account words cells' widths; nil in the app.
  @Entry var accountWordsWidths: AccountWordsWidths? = nil
}
