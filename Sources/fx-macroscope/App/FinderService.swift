import AppKit

/// Finder's right-click "Open in FXMacroscope": a Service (declared in the bundle's
/// Info.plist from `scripts/info-services.plist`, as other apps declare theirs), so
/// it sits at the bottom of Finder's menu below a divider, with no extension and no
/// signing. It's the app's `NSApp.servicesProvider`; each folder on the pasteboard
/// opens as a folder dropped on the Dock icon does (`WindowManager.handleFolder`), and
/// a file opens its folder. Replaces FXFinderMenus's item for the app (the human, 9 Nov).
@MainActor
final class FinderService: NSObject {
  /// The Info.plist's `NSMessage`: the method below is `<message>:userData:error:`.
  static let message = "openInFXMacroscope"

  /// The Info.plist's other `NSMessage`: Edit in FXMacroscope.
  static let editMessage = "editInFXMacroscope"

  private let open: @MainActor (URL) -> Void
  private let edit: @MainActor ([URL]) -> Void

  init(
    open: @escaping @MainActor (URL) -> Void, edit: @escaping @MainActor ([URL]) -> Void = { _ in }
  ) {
    self.open = open
    self.edit = edit
  }

  /// Finder's "Edit in FXMacroscope" (editor sessions): each file on the pasteboard in an
  /// editor, in the window of its microspace.
  @objc func editInFXMacroscope(
    _ pasteboard: NSPasteboard, userData: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let files = Self.files(on: pasteboard)
    guard !files.isEmpty else {
      error.pointee = "FXMacroscope edits files, and there was none to edit." as NSString
      return
    }
    edit(files)
  }

  /// The files to edit, in order and once each: the pasteboard's file URLs (else paths
  /// given as text) that are existing files, not folders.
  static func files(on pasteboard: NSPasteboard, fileManager: FileManager = .default) -> [URL] {
    var files: [URL] = []
    for url in urls(on: pasteboard) {
      var isFolder: ObjCBool = false
      guard fileManager.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue
      else { continue }
      let file = url.standardizedFileURL
      if !files.contains(file) { files.append(file) }
    }
    return files
  }

  private static func urls(on pasteboard: NSPasteboard) -> [URL] {
    let urls =
      (pasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    guard urls.isEmpty, let text = pasteboard.string(forType: .string) else { return urls }
    return text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.hasPrefix("/") }
      .map { URL(fileURLWithPath: $0) }
  }

  @objc func openInFXMacroscope(
    _ pasteboard: NSPasteboard, userData: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let folders = Self.folders(on: pasteboard)
    guard !folders.isEmpty else {
      error.pointee = "FXMacroscope opens folders, and there was none to open." as NSString
      return
    }
    folders.forEach(open)
  }

  /// The folders to open, in order and once each: the pasteboard's file URLs (else a
  /// path given as text, a `FilePath` context), a file standing for its folder.
  /// Anything that isn't an existing file or folder is dropped.
  static func folders(on pasteboard: NSPasteboard, fileManager: FileManager = .default) -> [URL] {
    var folders: [URL] = []
    for url in urls(on: pasteboard) {
      var isFolder: ObjCBool = false
      guard fileManager.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
      let folder = (isFolder.boolValue ? url : url.deletingLastPathComponent()).standardizedFileURL
      if !folders.contains(folder) { folders.append(folder) }
    }
    return folders
  }
}
