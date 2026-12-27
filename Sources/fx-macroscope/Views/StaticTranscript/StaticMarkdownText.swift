import AppKit
import MacsSharedSwiftUI

/// Text drawn one way and copied another: a task's mark (☑) copies as the markdown it
/// came from (`- [x]`, or `[x]` after a numbered item's `1.`), so a copied task list
/// pastes back as a task list.
enum StaticCopyText {
  static let key = NSAttributedString.Key("au.fjcp.fx-macroscope.copyText")

  /// Marks the task's mark at the start of `string` to copy as `[c]` (`TaskState.marker`),
  /// or `- [c]` when it stands in for a bullet's marker (`bullet`), as `TranscriptCopyText`
  /// copies it.
  static func mark(
    _ string: NSMutableAttributedString, as task: MarkdownBlock.Kind.TaskState, bullet: Bool = false
  ) {
    let length = (TranscriptBlockView.taskMark(task) as NSString).length
    guard string.length >= length else { return }
    let value = (bullet ? "- " : "") + "[\(task.marker)]"
    string.addAttribute(key, value: value, range: NSRange(location: 0, length: length))
  }

  /// The text of `string` from `lower` to `upper` (UTF-16 offsets) as it copies: a stretch
  /// carrying `key` is its value, whole when the cut takes any of it.
  static func text(of string: NSAttributedString, from lower: Int, to upper: Int) -> String {
    let lower = min(max(lower, 0), string.length)
    let upper = min(max(upper, lower), string.length)
    guard lower < upper else { return "" }
    let plain = string.string as NSString
    var text = ""
    string.enumerateAttribute(key, in: NSRange(location: lower, length: upper - lower)) { value, range, _ in
      if let value = value as? String {
        text += value
      } else {
        text += plain.substring(with: range)
      }
    }
    return text
  }
}
