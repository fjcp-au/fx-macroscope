import Foundation

/// `~/.config/fx-macroscope/hosts.toml`: the registered SSH hosts as `[[hosts]]` tables.
/// The app writes it from the host editor; hand edits are fine with the app closed. Reads
/// exactly what it writes (basic strings, integers, booleans, `#` comments) and skips keys
/// it doesn't know, so a hand-added key survives a read but not the next save.
package enum HostsFile {
  package static let header = """
    # FXMacroscope's registered SSH hosts (Open Remote Microspace › Add/Edit).
    # Written by the app on every change, so edit by hand only while it is closed.

    """

  package static func render(_ hosts: [SSHHost]) -> String {
    header
      + hosts.map { host in
        var lines = [
          "[[hosts]]",
          "id          = \(quote(host.id.uuidString))",
          "name        = \(quote(host.name))",
          "destination = \(quote(host.destination))",
        ]
        if let port = host.port { lines.append("port        = \(port)") }
        return lines.joined(separator: "\n") + "\n"
      }.joined(separator: "\n")
  }

  package struct ParseError: Error, Equatable, CustomStringConvertible {
    package init(line: Int, reason: String) {
      self.line = line
      self.reason = reason
    }

    package let line: Int
    package let reason: String
    package var description: String { "line \(line): \(reason)" }
  }

  /// Every host in `text`. Any line or table it can't read fails the whole file, so the
  /// caller can keep it from being overwritten.
  package static func parse(_ text: String) -> Result<[SSHHost], ParseError> {
    do throws(ParseError) {
      return .success(
        try tables(in: text).map { line, fields throws(ParseError) in
          try host(from: fields, line: line)
        })
    } catch {
      return .failure(error)
    }
  }

  /// Each `[[hosts]]` table's fields, with the line its header is on.
  private static func tables(in text: String) throws(ParseError) -> [(Int, [String: Value])] {
    var tables: [(Int, [String: Value])] = []
    for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      let number = index + 1
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty || line.hasPrefix("#") { continue }
      if line == "[[hosts]]" {
        tables.append((number, [:]))
        continue
      }
      guard !tables.isEmpty else {
        throw ParseError(line: number, reason: "expected [[hosts]] before \(line)")
      }
      guard let equals = line.firstIndex(of: "=") else {
        throw ParseError(line: number, reason: "expected key = value")
      }
      let key = line[..<equals].trimmingCharacters(in: .whitespaces)
      let rest = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
      guard let value = Value(rest) else {
        throw ParseError(line: number, reason: "can't read the value of \(key)")
      }
      tables[tables.count - 1].1[key] = value
    }
    return tables
  }

  private static func host(from fields: [String: Value], line: Int) throws(ParseError) -> SSHHost {
    func string(_ key: String) throws(ParseError) -> String {
      guard case .string(let text) = fields[key] else {
        throw ParseError(line: line, reason: "the host needs \(key) as a quoted string")
      }
      return text
    }
    guard let id = UUID(uuidString: try string("id")) else {
      throw ParseError(line: line, reason: "id is not a UUID")
    }
    var port: Int?
    switch fields["port"] {
    case nil: port = nil
    case .integer(let value): port = value
    default: throw ParseError(line: line, reason: "port must be a number")
    }
    // `use-rust-mica` (v1.13.0–v1.14.0) is skipped like any other unknown key: there is
    // one MICA now. The next save drops it.
    return SSHHost(
      id: id, name: try string("name"), destination: try string("destination"), port: port)
  }

  package enum Value: Equatable {
    case string(String)
    case integer(Int)
    case boolean(Bool)

    /// A value with its optional trailing `# comment`.
    package init?(_ text: String) {
      if text.hasPrefix("\"") {
        guard let (string, rest) = HostsFile.unquote(text),
          rest.isEmpty || rest.hasPrefix("#")
        else { return nil }
        self = .string(string)
        return
      }
      let bare = String(text.prefix { $0 != "#" }).trimmingCharacters(in: .whitespaces)
      switch bare {
      case "true": self = .boolean(true)
      case "false": self = .boolean(false)
      default:
        guard let number = Int(bare) else { return nil }
        self = .integer(number)
      }
    }
  }

  /// A TOML basic string.
  package static func quote(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\t": out += "\\t"
      case "\r": out += "\\r"
      case _ where scalar.value < 0x20 || scalar.value == 0x7F:
        out += String(format: "\\u%04X", scalar.value)
      default: out.unicodeScalars.append(scalar)
      }
    }
    return out + "\""
  }

  /// Reads a basic string from the start of `text`; returns it and what follows, trimmed.
  package static func unquote(_ text: String) -> (String, String)? {
    var scalars = text.unicodeScalars.dropFirst()
    var out = String.UnicodeScalarView()
    while let scalar = scalars.popFirst() {
      switch scalar {
      case "\"":
        return (
          String(out),
          String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        )
      case "\\":
        guard let escape = scalars.popFirst() else { return nil }
        switch escape {
        case "\"": out.append("\"")
        case "\\": out.append("\\")
        case "n": out.append("\n")
        case "t": out.append("\t")
        case "r": out.append("\r")
        case "u":
          let hex = String(String.UnicodeScalarView(scalars.prefix(4)))
          guard hex.count == 4, let value = UInt32(hex, radix: 16),
            let decoded = Unicode.Scalar(value)
          else { return nil }
          scalars = scalars.dropFirst(4)
          out.append(decoded)
        default: return nil
        }
      default: out.append(scalar)
      }
    }
    return nil
  }
}
