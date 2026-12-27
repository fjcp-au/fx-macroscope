import AppKit
import Foundation
import MacsModel

/// What a clicked terminal link opens: a file it names — possibly with a `:line` or
/// `:line:col` suffix, as compilers and test runners print them — the suffix dropped, as
/// `LinkPolicy` says (205003): a document opens with its default app, as a double-click in
/// the Finder would (the human, 22 Nov); any other file or folder (a `.command`, an app, a
/// script) is shown in Finder. A web or mail address opens; any other scheme
/// (`fx-macroscope:`, `ssh:`) does nothing. The click itself is
/// SwiftTerm's: cmd-click on its implicit, Ghostty-style matches (paths, `file.swift:12`,
/// `file.swift:12:4`) arrives at the delegate's `requestOpenLink`; the default handler
/// would try to open the path WITH its suffix, which names no file. Relative paths
/// resolve against the session's working directory — nil for a remote session, where a
/// local path can't be meant: the click then does nothing (the same exclusion as Open in
/// Finder).
@MainActor
package enum TerminalLink {
  /// What a clicked link should do.
  package enum Route: Equatable {
    /// A document on this Mac: open it with its default app.
    case file(URL)
    /// Any other file or folder on this Mac: show it in Finder.
    case reveal(URL)
    /// A web or mail address: hand it to its default app.
    case native(URL)
    /// Not a link at all, a scheme the policy refuses, or a file this Mac can't mean (a
    /// remote session's): ignore.
    case ignore
  }

  /// Decides the route for `link`, resolving a relative path against `workingDirectory`
  /// (nil for a remote session — every path is then unopenable locally).
  package static func route(_ link: String, workingDirectory: String?) -> Route {
    // SwiftTerm routes only its own regex matches here: explicit schemes (its list —
    // https, mailto, ssh, gemini, …) and filesystem paths. A compiler's
    // `name.swift:3` ALSO parses as a scheme URL (`name.swift` is a legal scheme name),
    // so a bare scheme word is not enough — require a hierarchical `://` or one of the
    // colon schemes that have no authority. A `file:` URL is judged as its path.
    if let url = URL(string: link), let scheme = url.scheme,
      link.contains("://") || Self.schemelessSchemes.contains(scheme)
    {
      return route(LinkPolicy.action(for: url))
    }
    let expanded = NSString(string: link).expandingTildeInPath
    guard let path = Self.parse(expanded, workingDirectory: workingDirectory) else {
      return .ignore
    }
    return route(LinkPolicy.action(for: URL(fileURLWithPath: path)))
  }

  /// The route for the policy's action: no viewer here, so a viewer's file is revealed.
  private static func route(_ action: LinkAction) -> Route {
    switch action {
    case .web(let url): .native(url)
    case .defaultApp(let url): .file(url)
    case .viewer(let url), .reveal(let url): .reveal(url)
    case .refuse: .ignore
    }
  }

  /// The URL a click on `link` opens with its default app, nil for none.
  package static func target(_ link: String, workingDirectory: String?) -> URL? {
    switch route(link, workingDirectory: workingDirectory) {
    case .file(let url), .native(let url): url
    case .reveal, .ignore: nil
    }
  }

  /// What the hover pop-up says for `link` (085434): the target (the URL, or the path) and
  /// what a click does, by the same route a click takes. Nil for a link a click ignores,
  /// so no pop-up promises what will not happen. `needsCommand` is the view's mode asking
  /// for ⌘ (`…WithModifier`): the hint then says "⌘-click".
  package static func hover(
    for link: String, workingDirectory: String?, needsCommand: Bool
  ) -> LinkHoverContent? {
    let click = needsCommand ? "⌘-click" : "click"
    switch route(link, workingDirectory: workingDirectory) {
    case .file(let url): return LinkHoverContent(
      target: shownTarget(url), hints: "\(click) opens it")
    case .native(let url): return LinkHoverContent(
      target: shownTarget(url), hints: "\(click) opens it in its app")
    case .reveal(let url): return LinkHoverContent(
      target: shownTarget(url), hints: "\(click) shows it in Finder")
    case .ignore: return nil
    }
  }

  /// A file URL shows as its path, any other as its address.
  private static func shownTarget(_ url: URL) -> String {
    url.isFileURL ? url.path : url.absoluteString
  }

  /// Follows a click on `link`: opens, reveals, or does nothing, through `opener`.
  package static func open(_ link: String, workingDirectory: String?, opener: LinkOpener) {
    switch route(link, workingDirectory: workingDirectory) {
    case .file(let url), .native(let url): opener.open(url)
    case .reveal(let url): opener.reveal(url)
    case .ignore: opener.refuse()
    }
  }

  /// URL schemes with no `//` after the colon (SwiftTerm's list, minus the
  /// path-shaped ones): enough to recognise `mailto:` & co. without letting a
  /// `name.ext:digits` count as a scheme.
  private static let schemelessSchemes: Set<String> = ["mailto", "tel", "magnet", "news"]

  /// The file behind a possibly suffixed path: `/abs/file.swift:12:4`,
  /// `~/file.swift:12`, `Sources/Foo.swift:12` (against `workingDirectory`). One
  /// `:N` suffix is a line (the compiler's form); two are `:line:col`; both are dropped.
  /// The path must exist (SwiftTerm already checked; this keeps the route honest). A
  /// directory counts: `Sources:12` shows the folder in Finder. A bare word with no
  /// extension and no line (`make`) is not a file, so it falls through (SwiftTerm's regex would not have matched it anyway, but
  /// the guard keeps the route honest on its own).
  static func parse(_ link: String, workingDirectory: String?) -> String? {
    var candidate = link
    var suffixed = false
    // Peel numeric suffixes from the right: a line, then a line before a column.
    for _ in 0..<2 {
      guard let suffix = candidate.range(of: #":(\d+)$"#, options: .regularExpression) else { break }
      candidate.removeSubrange(suffix)
      suffixed = true
    }
    guard suffixed || candidate.contains(".") else { return nil }
    let path =
      candidate.hasPrefix("/") || candidate.hasPrefix("~")
      ? candidate
      : workingDirectory.map { URL(fileURLWithPath: $0).appending(path: candidate).path }
        ?? candidate
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    return path
  }
}
