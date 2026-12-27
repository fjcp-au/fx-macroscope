import Foundation

/// One key set in a config file's text, every other line left as it was: the writer under
/// the editor-context migration (`EditorContextSetting`).
package enum ConfigTextEdit {
  /// `existing` (a config file's text; nil for none) with `[table] key` set to `value` (a
  /// TOML value as written, e.g. `"ask"` or `true`): the line replaced where there is one
  /// (in the first `[table]`, or a dotted `table.key` at the top level), added to the table
  /// where there isn't one, the table added where there isn't one. No text at all becomes
  /// a new file, with the macrospace config's `format` and `version`.
  package static func set(_ existing: String?, table: String, key: String, value: String) -> String {
    let line = "\(key) = \(value)"
    guard let existing, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return """
        format  = "\(MacroSpaceConfig.format)"
        version = \(MacroSpaceConfig.version)

        [\(table)]
        \(line)

        """
    }
    var lines = existing.components(separatedBy: "\n")
    // Found as the reader finds them (`TopLevelTOML`): the first `[table]`, the key in it,
    // and a dotted `table.key` at the top level.
    var current: String?
    var tableHeader: Int?
    var inFirstTable = false
    var keyLine: Int?
    var dottedLine: Int?
    for (index, kind) in kinds(of: lines).enumerated() {
      switch kind {
      case .header(let name):
        inFirstTable = false
        current = name
        if name == table, tableHeader == nil {
          tableHeader = index
          inFirstTable = true
        }
      case .pair(let pairKey):
        if current == nil, pairKey == "\(table).\(key)", dottedLine == nil { dottedLine = index }
        if inFirstTable, pairKey == key, keyLine == nil { keyLine = index }
      case .other:
        break
      }
    }
    if let found = keyLine {
      lines[found] = replacing(lines[found], key: key, value: value)
    } else if let found = dottedLine {
      lines[found] = replacing(lines[found], key: "\(table).\(key)", value: value)
    } else if let header = tableHeader {
      let carriageReturn = lines[header].hasSuffix("\r") ? "\r" : ""
      lines.insert(line + carriageReturn, at: header + 1)
    } else {
      if lines.last == "" { lines.removeLast() }
      let separator = lines.isEmpty ? [] : [""]
      return (lines + separator + ["[\(table)]", line]).joined(separator: "\n") + "\n"
    }
    return lines.joined(separator: "\n")
  }

  /// What a line of a config file is, as `TopLevelTOML` reads it.
  private enum LineKind: Equatable {
    /// A table header, `[ name ]` as `name`.
    case header(String)
    /// A `key = value` pair (its first line, when a list spans several).
    case pair(String)
    /// A blank line, a comment, a list's later lines, anything else.
    case other
  }

  private static func kinds(of lines: [String]) -> [LineKind] {
    var kinds: [LineKind] = []
    var inList = false
    for raw in lines {
      let text = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
      let line = TopLevelTOML.uncommented(text).trimmingCharacters(in: .whitespaces)
      if inList {
        if line.contains("]") { inList = false }
        kinds.append(.other)
      } else if line.hasPrefix("[") {
        kinds.append(.header(line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))))
      } else if let equals = line.firstIndex(of: "=") {
        let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("["), !value.contains("]") { inList = true }
        kinds.append(.pair(line[..<equals].trimmingCharacters(in: .whitespaces)))
      } else {
        kinds.append(.other)
      }
    }
    return kinds
  }

  /// `original` with its value set to `value`, keeping a comment on the line and its line
  /// ending.
  private static func replacing(_ original: String, key: String, value: String) -> String {
    let carriageReturn = original.hasSuffix("\r")
    let body = carriageReturn ? String(original.dropLast()) : original
    let comment = String(body.dropFirst(TopLevelTOML.uncommented(body).count))
    var line = "\(key) = \(value)"
    if !comment.isEmpty { line += " " + comment }
    return line + (carriageReturn ? "\r" : "")
  }
}
