import AppKit

/// A link to a local file that isn't there is drawn red (item 085313). Display only: the
/// app asks whether a path exists and opens nothing.
enum MissingLink {
  /// The colour of a link to a missing file; follows light and dark mode.
  static var color: NSColor { .systemRed }

  /// The hover pop-up's status line for such a link (085434's `LinkHoverContent.status`,
  /// drawn in red).
  static let hoverStatus = "Not found"

  /// Whether `file` is missing: under one of `roots` (the window's microspaces and the home
  /// folder) and not there, as `exists` says. A path outside every root is never missing.
  static func isMissing(_ file: URL, roots: [URL], exists: (String) -> Bool) -> Bool {
    let path = file.standardizedFileURL.resolvingSymlinksInPath().path
    let inside = roots.contains { root in
      let top = root.standardizedFileURL.resolvingSymlinksInPath().path
      return path == top || path.hasPrefix(top == "/" ? "/" : top + "/")
    }
    return inside && !exists(file.standardizedFileURL.path)
  }
}

/// Whether the file a link leads to is missing; the rows draw such a link red.
typealias StaticMissingLink = (StaticLink.Target) -> Bool

/// One row's answer to "is this link missing?": the click's own resolver
/// (`StaticTranscriptController.linkFile`), then `MissingLink.isMissing`. It keeps its
/// answers for the row's life, so a path is looked up once per row build; a row built again
/// (`StaticTranscriptController`, at a turn's end) gets a new one.
@MainActor
final class MissingLinkCheck {
  private let base: URL
  private let macrospace: URL?
  private let roots: () -> [URL]
  private let exists: (String) -> Bool
  private var known: [String: Bool] = [:]
  /// Whether any link it was asked about is missing.
  private(set) var foundMissing = false

  init(
    base: URL, macrospace: URL?, roots: @escaping () -> [URL],
    exists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
  ) {
    self.base = base
    self.macrospace = macrospace
    self.roots = roots
    self.exists = exists
  }

  func isMissing(_ link: StaticLink.Target) -> Bool {
    guard let file = StaticTranscriptController.linkFile(link, base: base, macrospace: macrospace)?.url else { return false }
    let path = file.standardizedFileURL.path
    if let answer = known[path] { return answer }
    let answer = MissingLink.isMissing(file, roots: roots(), exists: exists)
    known[path] = answer
    if answer { foundMissing = true }
    return answer
  }
}
