import Foundation
import UniformTypeIdentifiers

/// What a clicked link may do (205003; fx-agents-arch's
/// `2026-12-02-security-fixes-macs-url-and-links.md`, macs-2). Link text is agent-written,
/// so a click never runs anything: only web and mail addresses, the window's own files and
/// plain documents open; any other file is shown in Finder, and any other scheme beeps.
package enum LinkAction: Equatable, Sendable {
  /// `http`, `https` or `mailto`: open with the default app.
  case web(URL)
  /// A file of the window's microspaces: open in a viewer.
  case viewer(URL)
  /// An existing document (`LinkPolicy.isDocument`): open with its default app.
  case defaultApp(URL)
  /// Any other existing file or folder: show it in Finder, selected.
  case reveal(URL)
  /// Any other scheme, `fx-macroscope:` included, or a file that doesn't exist: beep.
  case refuse
}

/// The one policy every link click goes through: the transcript's, the terminal's
/// cmd-click, the link menu's and a mail file's.
package enum LinkPolicy {
  /// The schemes that open with the default app, with no file check.
  package static let webSchemes: Set<String> = ["http", "https", "mailto"]

  /// What a click on `url` does. A `file:` URL is taken as its path; `isViewerFile` says
  /// whether a file is one of the window's microspaces' (false where no viewer can open).
  package static func action(
    for url: URL, isViewerFile: (URL) -> Bool = { _ in false },
    fileManager: FileManager = .default
  ) -> LinkAction {
    let scheme = url.scheme?.lowercased()
    if let scheme, webSchemes.contains(scheme) { return .web(url) }
    guard scheme == "file" else { return .refuse }
    let file = URL(fileURLWithPath: url.path)
    if isViewerFile(file) { return .viewer(file) }
    // Symlinks first: a `.txt` link to a `.command` is judged as the `.command`.
    let resolved = file.resolvingSymlinksInPath()
    var isFolder: ObjCBool = false
    guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isFolder) else {
      return .refuse
    }
    if isFolder.boolValue { return .reveal(file) }
    return isDocument(resolved, fileManager: fileManager) ? .defaultApp(file) : .reveal(file)
  }

  /// Whether `file` (symlinks already resolved) is a document its default app may open:
  /// first, no execute bit, and none of the types that run (an executable, a script, a
  /// bundle, a configuration profile), since a shell script is text and a profile is XML;
  /// then text, an image, a PDF, audio or a movie. Anything else (a `.jar`, a `.py`, a
  /// `.shortcut`) is not: a list of what is dangerous is never complete, and some default
  /// apps run what they open.
  ///
  /// The type comes from Launch Services, which a sandboxed process can't reach: there
  /// every file is of a dynamic type, so nothing is a document and every file is revealed.
  package static func isDocument(_ file: URL, fileManager: FileManager = .default) -> Bool {
    guard let attributes = try? fileManager.attributesOfItem(atPath: file.path),
      let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue, mode & 0o111 == 0
    else { return false }
    if let judge = documentJudge { return judge(file) }
    let type =
      (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
      ?? UTType(filenameExtension: file.pathExtension)
    guard let type else { return false }
    let runs: [UTType] = [.executable, .script, .package] + profileTypes
    guard !runs.contains(where: type.conforms(to:)) else { return false }
    let documents: [UTType] = [.text, .image, .pdf, .audio, .movie]
    return documents.contains(where: type.conforms(to:))
  }

  /// A test seam (121304): when set, it answers the type judgement of `isDocument` (after the
  /// execute-bit check) for the task and its children, so a test never asks Launch Services,
  /// which a sandboxed process can't reach. Production sets nothing. Task-local, so tests
  /// running in parallel don't see each other's.
  @TaskLocal package static var documentJudge: (@Sendable (URL) -> Bool)?

  /// The extensions `withTestTypes` calls documents: what Launch Services would say for them.
  package static let testDocumentExtensions: Set<String> = [
    "txt", "md", "png", "jpg", "jpeg", "gif", "pdf", "swift", "json", "log", "mp3", "mov",
  ]

  /// Runs `body` with a judge that calls a file a document by its extension alone.
  package static func withTestTypes<T>(_ body: () throws -> T) rethrows -> T {
    try $documentJudge.withValue({ testDocumentExtensions.contains($0.pathExtension.lowercased()) }) {
      try body()
    }
  }

  /// Configuration profiles: opening one starts installing it in System Settings.
  static let profileTypes: [UTType] = ["com.apple.mobileconfig", "com.apple.configprofile"]
    .compactMap { UTType($0) }
}
