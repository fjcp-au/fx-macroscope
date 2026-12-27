import Foundation
import MacsShared
import MacsTerminal
import MicroProtocol

/// What a `[[wiki link]]` of a viewer's document names, by the viewer process's answer
/// (092459; the rule is in fx-microtoolbox's docs: a unique path ending in the work tree).
enum WikiTarget: Equatable {
  /// One file, as a path relative to the microspace's root.
  case path(String)
  /// No one file: the sentence to show (missing, or ambiguous with its matches).
  case problem(String)
  /// Not answered yet: drawn as a plain link, and a click waits.
  case pending
}

extension AppModel {
  /// The target of a viewer's `wiki:` link; nil for any other link.
  func wikiTarget(_ link: String, from viewer: ViewerSession) -> WikiTarget? {
    guard let (file, _) = WikiLink.parse(link) else { return nil }
    guard let answer = viewer.document.wikiAnswer(file) else { return .pending }
    return Self.wikiTarget(answer, file: file, documentPath: viewer.path)
  }

  /// The answer as a target. An unanswered request (an older harness or viewer process)
  /// reads as before: beside the document, `.md` added when there is no extension.
  nonisolated static func wikiTarget(_ answer: WikiAnswer, file: String, documentPath: String)
    -> WikiTarget
  {
    switch answer {
    case .file(let path): return .path(path)
    case .unanswered:
      let folder = (documentPath as NSString).deletingLastPathComponent
      let beside = WikiLink.fallbackPath(file)
      let joined = folder.isEmpty ? beside : folder + "/" + beside
      return .path(normalized(joined))
    case .missing, .ambiguous:
      return .problem(answer.problem(target: file) ?? "")
    }
  }

  /// `path` with its `.` and `..` segments resolved (a `..` at the start stays).
  nonisolated static func normalized(_ path: String) -> String {
    var parts: [Substring] = []
    for part in path.split(separator: "/") {
      if part == "." { continue }
      if part == "..", let last = parts.last, last != ".." {
        parts.removeLast()
      } else {
        parts.append(part)
      }
    }
    return parts.joined(separator: "/")
  }

  /// The file a `.path` target is, on this Mac; nil for a remote microspace.
  func wikiFileURL(_ path: String, from viewer: ViewerSession) -> URL? {
    viewer.rootURL?.appendingPathComponent(path).standardizedFileURL
  }

  /// Asks the viewer process about a `wiki:` link (once per reading) and returns when
  /// the answer is held.
  func awaitWikiLink(_ link: String, from viewer: ViewerSession) async {
    guard let (file, _) = WikiLink.parse(link) else { return }
    _ = await viewer.document.wikiLink(file)
  }

  /// A viewer's `wiki:` link's hover pop-up; nil when it isn't one.
  func wikiHover(_ link: String, from viewer: ViewerSession) -> LinkHoverContent?? {
    guard let target = wikiTarget(link, from: viewer) else { return nil }
    switch target {
    case .pending: return .some(nil)
    case .problem(let text):
      let name = WikiLink.parse(link)?.file ?? link
      return .some(LinkHoverContent(target: name, hints: nil, status: text))
    case .path(let path):
      guard let url = wikiFileURL(path, from: viewer) else {
        return .some(LinkHoverContent(target: path, hints: nil, status: nil))
      }
      if viewerLinkIsMissing(link, from: viewer) {
        return .some(
          LinkHoverContent(target: url.path, hints: nil, status: MissingLink.hoverStatus))
      }
      guard canOpenViewer(of: url) else { return .some(nil) }
      return .some(
        LinkHoverContent(
          target: url.path, hints: LinkClick.hints(for: url, opensInApp: true), status: nil))
    }
  }

  /// A click on a viewer's `wiki:` link; false when it isn't one.
  func openWikiLink(_ link: String, from viewer: ViewerSession, click: LinkClick) -> Bool {
    guard let (file, _) = WikiLink.parse(link) else { return false }
    // An answer not held yet is awaited, and the click acts on that answer itself.
    if let held = viewer.document.wikiAnswer(file) {
      openWikiAnswer(held, file: file, from: viewer, click: click)
      return true
    }
    Task { @MainActor [weak self, weak viewer] in
      guard let viewer else { return }
      let answer = await viewer.document.wikiLink(file)
      self?.openWikiAnswer(answer, file: file, from: viewer, click: click)
    }
    return true
  }

  func openWikiAnswer(
    _ answer: WikiAnswer, file: String, from viewer: ViewerSession, click: LinkClick
  ) {
    let name = (file as NSString).lastPathComponent
    switch Self.wikiTarget(answer, file: file, documentPath: viewer.path) {
    case .pending: break
    case .problem(let text):
      alert = AppAlert(title: "Couldn't open “\(name)”", message: text)
    case .path(let path):
      openViewerFile(
        wikiFileURL(path, from: viewer), remotePath: path, name: name, from: viewer, click: click)
    }
  }
}
