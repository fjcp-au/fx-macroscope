import EditorCore
import Foundation
import MacsEditor

/// File links in an answer (v1.96.0; fx-agents-arch's `docs/editor-sessions-design.md`,
/// "Scope: an editing environment"): a path in inline code (`Sources/App.swift:42`) that
/// names a file of the microspace becomes a link, and a link to a file, made so or written
/// as a markdown link, opens there: `path:42`, `path:42:17`, `path#L42` and
/// `path#L42-L50` open the editor at that place. Mac only; the answers' views are
/// MacsShared's, untouched: the markdown is rewritten before they draw it, and their link
/// clicks come back through SwiftUI's `openURL`.
enum TranscriptFileLinks {
  /// The scheme of a link made from inline code: it carries the code's text.
  static let scheme = "fx-macroscope-file"

  /// `markdown` with each inline-code span naming a file (by `isFile`) made a link to it.
  /// Fenced code blocks, and code already inside a link's text, are left alone.
  static func linkify(
    _ markdown: String, base: URL, macrospace: URL?, isFile: (URL) -> Bool
  ) -> String {
    guard markdown.contains("`") else { return markdown }
    var fence: String?
    var lines: [String] = []
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.drop { $0 == " " }
      if let open = fence {
        if trimmed.hasPrefix(open) { fence = nil }
        lines.append(String(line))
        continue
      }
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        fence = String(trimmed.prefix(3))
        lines.append(String(line))
        continue
      }
      lines.append(linkifyLine(String(line), base: base, macrospace: macrospace, isFile: isFile))
    }
    return lines.joined(separator: "\n")
  }

  private static let codeSpan = try? NSRegularExpression(pattern: "(?<!`)`([^`\\n]+)`(?!`)")

  private static func linkifyLine(
    _ line: String, base: URL, macrospace: URL?, isFile: (URL) -> Bool
  ) -> String {
    guard line.contains("`"), let codeSpan else { return line }
    let ns = line as NSString
    var out = ""
    var at = 0
    for match in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
      let span = match.range
      let code = ns.substring(with: match.range(at: 1))
      out += ns.substring(with: NSRange(location: at, length: span.location - at))
      at = NSMaxRange(span)
      let inLinkText =
        span.location > 0 && ns.substring(with: NSRange(location: span.location - 1, length: 1)) == "["
        && ns.substring(from: NSMaxRange(span)).hasPrefix("](")
      if !inLinkText, let target = resolve(code, base: base, macrospace: macrospace), isFile(target.file),
        let encoded = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
      {
        out += "[`\(code)`](\(scheme):\(encoded))"
      } else {
        out += ns.substring(with: span)
      }
    }
    return out + ns.substring(from: at)
  }

  /// The file and place a clicked link names: one made from inline code, or a markdown
  /// link with no scheme (a relative path); nil for a web link and the like.
  static func target(
    of url: URL, base: URL, macrospace: URL?
  ) -> (file: URL, place: EditorPlace?)? {
    let spec: String
    if url.scheme == scheme {
      spec = String(url.absoluteString.dropFirst(scheme.count + 1))
    } else if url.scheme == nil {
      spec = url.relativeString
    } else if url.scheme == "file" {
      // FileLinks reads the URL itself: another host is refused, the fragment kept, and the
      // text decoded once.
      spec = url.absoluteString
    } else {
      return nil
    }
    return resolve(spec, base: base, macrospace: macrospace)
  }

  /// A path with an optional place, as a file of `base`: the rule is fx-scopekit's
  /// `FileLinks.resolve` (060530); this wraps its answer as a file URL. `inside` is
  /// ignored, so a file outside every microspace still goes to Finder. `macrospace` is the
  /// window's macrospace root; `/` counts as none.
  static func resolve(
    _ spec: String, base: URL, macrospace: URL?
  ) -> (file: URL, place: EditorPlace?)? {
    let root = macrospace.map { $0.standardizedFileURL.path }.flatMap { $0 == "/" ? nil : $0 }
    let linkBase = FileLinks.Base(
      microspace: base.standardizedFileURL.path, macrospace: root, home: NSHomeDirectory())
    guard let found = FileLinks.resolve(spec, base: linkBase) else { return nil }
    return (URL(fileURLWithPath: found.path), found.place)
  }
}
