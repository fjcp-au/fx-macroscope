import Foundation
import MacsShared
import MicroProtocol

/// What a right-click Copy takes from the transcript (21 Nov: nothing in it is selectable,
/// so Copy is the way out): one row, or one block of an answer. Each is the text of the
/// thing under the pointer and nothing else; the whole transcript is the Edit menu's.
enum TranscriptCopyText {
  /// One row: the saved entry's text (`MicaTranscript.text`: the substance, not what a
  /// collapsed row summarizes). A tool row is what it shows when opened, whether it is open
  /// or not (`tool`); a shell row is the command, its output and a non-zero exit code. The
  /// divider is not text (""). A shown card is its text alone, without its label.
  @MainActor static func row(_ content: MicaTranscript.Content, in transcript: MicaTranscript) -> String {
    if case .shown(_, let shown) = content { return shown.text }
    guard case .tool(let name, let args, _, let log, let arguments) = content else {
      return transcript.text(content)
    }
    return tool(name: ToolArgsFormat.bareName(name), args: args, arguments: arguments, log: log)
  }

  /// A tool row as text: its title line (the name and the headline), then every line the
  /// opened row draws, from the same sources (`toolBody`, the shell and script lines, the
  /// visible log). So a call whose arguments say more than the headline (a long command, a
  /// file's content) is copied in full, and a value the row caps (`… N more lines`) is
  /// capped here too. `name` is the bare name, as the row has it.
  static func tool(
    name: String, args: String, arguments: [String: MicaJSONValue]?, log: [String]
  ) -> String {
    let headline = ToolArgsFormat.headline(tool: name, args: args)
    var lines = ["⏺ \(name)" + (headline.isEmpty ? "" : " \(headline)")]
    lines += toolBody(name: name, args: args, arguments: arguments).map(\.text)
    lines += ToolArgsFormat.shellLines(tool: name, args: args)
    lines += ToolArgsFormat.scriptLines(tool: name, args: args)
    lines += ToolArgsFormat.expandedLog(tool: name, args: args, log: log)
    return lines.joined(separator: "\n")
  }

  /// An opened tool row's body lines: the full arguments when MICA sent them (and they say
  /// more than the headline), else what the banner's `args` leave beyond the headline. The
  /// row draws these and its Copy takes them, so the two cannot differ.
  static func toolBody(
    name: String, args: String, arguments: [String: MicaJSONValue]?
  ) -> [ToolArgumentLines.Line] {
    ToolArgumentLines.styledLines(
      tool: name, headline: ToolFormat.headlineArgument(tool: name, args: args),
      arguments: arguments)
      ?? ToolArgsFormat.expandBody(tool: name, args: args).map { ToolArgumentLines.Line($0) }
  }

  /// The row menu's item for the whole row, named for its kind (23 Nov, backlog
  /// 20261123005900): never a bare "Copy", which is the selection's.
  static func rowTitle(_ content: MicaTranscript.Content) -> String {
    switch content {
    case .answer: "Copy Answer"
    case .shown: "Copy Output"
    case .submission, .harnessLine, .editorContext: "Copy Message"
    case .decision: "Copy Decision"
    case .tool: "Copy Tool Call"
    case .shell: "Copy Command"
    case .notice, .progress, .stray, .diagnostic: "Copy Notice"
    case .status: "Copy Status"
    case .turnUsage: "Copy Usage"
    case .historyEnd, .conversationDivider: "Copy Row"
    }
  }

  /// A block's menu item, named for what it copies; nil for a block with no text (a rule).
  static func blockTitle(_ block: MarkdownBlock) -> String? {
    switch block.kind {
    case .heading: "Copy Heading"
    case .paragraph: "Copy Paragraph"
    case .bulletList, .numberedList: "Copy List"
    case .quote: "Copy Quote"
    case .table: "Copy Table"
    case .code: "Copy Code"
    case .image: "Copy Image Text"
    case .rule: nil
    }
  }

  /// One block of an answer as plain text: the words as drawn, with no inline markup (bold,
  /// code and link marks are dropped; a link is its text). The shapes that are more than
  /// words keep a plain-text form that reads the same and survives a paste into markdown:
  /// a list keeps its markers (`- `, `1. `, `- [x] `, `- [-] `, `- [/] `) and its nesting, a table is a pipe
  /// table, and a code block is its code alone, with no fence.
  static func block(_ block: MarkdownBlock) -> String {
    switch block.kind {
    case .heading(_, let text, _): return text
    case .paragraph(let runs), .quote(let runs): return inline(runs)
    case .bulletList(let items): return list(items, numbered: false, depth: 0).joined(separator: "\n")
    case .numberedList(let items): return list(items, numbered: true, depth: 0).joined(separator: "\n")
    case .table(let header, _, let rows): return table(header: header, rows: rows)
    case .code(_, let code): return code.hasSuffix("\n") ? String(code.dropLast()) : code
    case .image(let source, let alt): return alt.isEmpty ? source : alt
    case .rule: return ""
    }
  }

  static func inline(_ runs: [MarkdownBlock.Run]) -> String {
    runs.map(\.text).joined()
  }

  /// A list's lines: each item under its marker, a nested list two spaces further in.
  private static func list(
    _ items: [MarkdownBlock.Kind.Item], numbered: Bool, depth: Int
  ) -> [String] {
    let indent = String(repeating: "  ", count: depth)
    var lines: [String] = []
    for (index, item) in items.enumerated() {
      var marker = numbered ? "\(index + 1). " : "- "
      if let task = item.task { marker += "[\(task.marker)] " }
      lines.append(indent + marker + inline(item.runs))
      for nested in item.nested {
        switch nested.kind {
        case .bulletList(let items):
          lines.append(contentsOf: list(items, numbered: false, depth: depth + 1))
        case .numberedList(let items):
          lines.append(contentsOf: list(items, numbered: true, depth: depth + 1))
        default:
          // Only lists nest under an item today; anything else keeps its text, indented.
          let text = block(nested)
          if !text.isEmpty {
            lines.append(
              contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map {
                indent + "  " + $0
              })
          }
        }
      }
    }
    return lines
  }

  /// A pipe table: the header, the rule under it, the rows. A `|` in a cell is escaped
  /// and a line break in one is a space, so every row stays one line.
  private static func table(header: [[MarkdownBlock.Run]], rows: [[[MarkdownBlock.Run]]]) -> String {
    func line(_ cells: [[MarkdownBlock.Run]]) -> String {
      let texts = cells.map {
        inline($0).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
      }
      return "| " + texts.joined(separator: " | ") + " |"
    }
    let rule = "|" + String(repeating: " --- |", count: max(1, header.count))
    return ([line(header), rule] + rows.map(line)).joined(separator: "\n")
  }
}
