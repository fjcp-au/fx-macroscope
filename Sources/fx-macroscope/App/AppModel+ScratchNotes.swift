import Foundation
import MacsModel
import MacsSharedCore

/// The scratch window's Notes row (macs-6; fx-agents-arch item `20261124132912`, design
/// `132912-scratch-note-design.md`): the shared scratch microspace's `notes/` folder as a
/// row of its own after the microspaces, newest first, each note titled by its first line
/// (live while it's open in an editor), else by its time. The notes and their folder are
/// left out of the shared microspace's own rows, so each shows once.
extension AppModel {
  /// The Notes row's id, and its chevron's key.
  static let scratchNotesRowID = "scratch-notes"
  /// The Notes row's help.
  static let scratchNotesHelp = "Your scratch notes, newest first (File › New Scratch Note, ⇧⌥⌘N)"

  /// The scratch window's shared scratch microspace (`isSharedScratch` is set only there).
  var sharedScratchMicrospace: MicroSpace? { store.microspaces.first(where: \.isSharedScratch) }

  /// The folder `folder` (a `WorkdirTree` key) of the microspace `id` is the shared scratch
  /// microspace's notes folder (a folder inside it is an ordinary one, review N2).
  func isScratchNotes(in id: MicroSpace.ID, folder: String?) -> Bool {
    guard ScratchNotes.isNotesFolder(folder) else { return false }
    return store.microspace(id)?.isSharedScratch == true
  }

  /// A viewer or editor of a scratch note: its row is under Notes, not its microspace.
  func isScratchNote(_ viewer: ViewerSession) -> Bool {
    isScratchNotes(in: viewer.microspaceID, folder: viewer.folder)
  }

  /// The Notes row and, when it is open, its notes' rows: none outside the scratch window,
  /// and none while the folder holds no note (it's there from the first New Scratch Note).
  /// Under Selected, only those on the selected path (item 042437).
  func scratchNoteItems(build: SidebarBuild) -> [SidebarItem] {
    listedOnSelectedPath(allScratchNoteItems(build: build))
  }

  private func allScratchNoteItems(build: SidebarBuild) -> [SidebarItem] {
    guard let shared = sharedScratchMicrospace, let root = shared.url else { return [] }
    let folder = root.appending(path: ScratchNotes.folderName, directoryHint: .isDirectory)
    let open = rowViewers.filter { $0.microspaceID == shared.id && isScratchNote($0) }
    var names = Set(
      SidebarFiles.listFromDisk(folder).entries
        .filter { !$0.isDirectory && !$0.name.hasPrefix(".") }.map(\.name))
    names.formUnion(open.map(\.name))
    guard !names.isEmpty else { return [] }
    let expanded = build.isExpanded(Self.scratchNotesRowID)
    var items = [
      SidebarItem(kind: .notes, depth: 1, id: Self.scratchNotesRowID, isExpanded: expanded)
    ]
    guard expanded else { return items }
    let notes = ScratchNotes.ordered(
      names.map { name in
        // A note named by its time needs no look at the disk for its date.
        let created =
          ScratchNotes.date(ofName: name) == nil
          ? scratchNoteCache.note(at: folder.appending(path: name)).created : nil
        return ScratchNotes.Listed(name: name, created: created)
      })
    let opens = offersViewers || offersEditors
    for note in notes {
      // A note's agent is a child row under the note's row, as a file's is (084222).
      let key = scratchNoteKey(note.name, in: shared.id)
      let viewers = open.filter { $0.name == note.name }
      for viewer in viewers {
        let agent = fileAgentPlace(fileKey: key, viewer: viewer)
        items.append(fileRow(.viewer(viewer.id), id: viewer.id, depth: 2, agent: agent))
        if let agent { items += fileAgentRows(agent, depth: 3) }
      }
      guard viewers.isEmpty else { continue }
      let url = folder.appending(path: note.name)
      let agent = fileAgentPlace(
        fileKey: key, microspaceID: shared.id, path: ScratchNotes.folderName + "/" + note.name,
        url: url)
      let file = SidebarFile(
        key: key, name: note.name, url: url, opens: opens, conversation: agent?.conversation,
        title: Self.scratchNoteTitle(name: note.name, firstLine: scratchNoteCache.note(at: url).title))
      items.append(fileRow(.file(file), id: file.key, depth: 2, agent: agent))
      if let agent { items += fileAgentRows(agent, depth: 3) }
    }
    return items
  }

  /// A note's row title: its first line's title, else its time (a note named by it), else
  /// its file's name.
  static func scratchNoteTitle(name: String, firstLine: String?) -> String {
    firstLine ?? ScratchNotes.date(ofName: name).map { ScratchNotes.timeTitle($0) } ?? name
  }

  /// An open note's row title, from its editor's text as it's typed (else its file's);
  /// nil for a viewer of anything else.
  func scratchNoteTitle(_ viewer: ViewerSession) -> String? {
    guard isScratchNote(viewer) else { return nil }
    let document = viewer.editor ?? fileSession(.editor, of: viewer)?.editor
    let firstLine: String?
    if let document {
      // `rev` is observed (`storage` isn't): the row redraws as the note is edited.
      _ = document.rev
      let storage = document.storage
      let head = storage.substring(
        with: NSRange(location: 0, length: min(storage.length, ScratchNotes.titleReadLimit)))
      firstLine = ScratchNotes.title(firstLineOf: head)
    } else {
      firstLine = viewer.fileURL.flatMap { scratchNoteCache.note(at: $0).title }
    }
    return Self.scratchNoteTitle(name: viewer.name, firstLine: firstLine)
  }
}

/// The closed scratch notes' first-line titles and creation dates, by path, read again
/// when a file's modification date changes.
@MainActor
final class ScratchNoteCache {
  private struct Entry {
    let modified: Date?
    let title: String?
    let created: Date?
  }

  private var entries: [String: Entry] = [:]

  func note(at url: URL) -> (title: String?, created: Date?) {
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
    let modified = values?.contentModificationDate
    if let entry = entries[url.path], entry.modified == modified, modified != nil {
      return (entry.title, entry.created)
    }
    let title = ScratchNotes.head(of: url).flatMap { ScratchNotes.title(firstLineOf: $0) }
    entries[url.path] = Entry(modified: modified, title: title, created: values?.creationDate)
    return (title, values?.creationDate)
  }
}
