import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsModel

/// File sessions (fx-agents-arch's stream D, fx-macroharness's "File sessions", v1.104.0):
/// every open editor or viewer is its file's session. It runs no agent of its own
/// (103935): an agent beside the file is a folder session attached to it.
///
/// - **The pane:** the view on the right, the attached agent's transcript on the left
///   with the composer under it, or a Start box (`FileSessionPaneView`); ⌥⌘T hides and
///   shows it.
/// - **The cursor:** an attached agent's messages carry its file's cursor and selection
///   (084231, `wireAttachedFile`).
/// - **The rows:** an orphan (its file gone, nothing matched) is a row of its own under the
///   folder the file was in, readable, not startable, until relinked to a file.
extension AppModel {
  // MARK: The attached file's cursor

  /// Gives an agent's pane its attached file's editor context (103935, macs-2): read from
  /// the store on each message, so a later attach or detach is followed.
  func wireAttachedFile(of pane: ProtocolPane, session id: Session.ID) {
    let maker = EditorContextMaker()
    pane.ownFileContext = { [weak self] in
      guard let self, let session = self.store.session(id), let path = session.attachedFile,
        let viewer = self.viewers.first(where: {
          $0.path == path && $0.microspaceID == session.microspaceID
        })
      else { return nil }
      return self.ownFileContext(of: self.primaryViewer(of: viewer), maker: maker)
    }
  }

  /// What an attached agent's message tells it about its file (fx-agents-arch's
  /// `2026-12-02-editor-cursor-to-agent-design.md`): the cursor, or the selection and its
  /// text, of the file's editor, with its `rev`, while the editor is shown: in a column,
  /// as the side panel never shows it (macs-30). Nil with the editor hidden (`isHidden`),
  /// with no editor, before the editor has its text, or before its
  /// text view has had a selection, or once the text has changed under it unseen: the
  /// agent then gets the `[file: …]` line. The selection is the one the editor stored
  /// (`ViewerSession.currentSelection`), so clicking into the composer keeps it.
  func ownFileContext(
    of viewer: ViewerSession, maker: EditorContextMaker = EditorContextMaker()
  ) -> EditorContext? {
    guard let editor = fileSession(.editor, of: viewer), !isHidden(editor),
      let selection = editor.currentSelection
    else { return nil }
    return maker.context(of: editor, selection: selection)
  }

  // MARK: File conversations

  /// The conversation of the file at `path` (relative to the microspace's root), if it
  /// has one: of two about one path, the one active last (the list's order).
  func fileConversation(path: String, in id: MicroSpace.ID) -> Conversation? {
    fileConversations[id]?.first { $0.about?.path == path && $0.about?.orphaned == false }
  }

  /// The orphaned file conversations of a microspace whose file was in `folder`
  /// (`WorkdirTree`'s form: nil for the root). Under the root too: those whose folder has
  /// gone from the disk, so each has a row somewhere.
  func orphans(in id: MicroSpace.ID, folder: String?) -> [FileOrphan] {
    let root = store.microspace(id)?.url
    return (fileConversations[id] ?? []).compactMap { conversation -> FileOrphan? in
      guard let about = conversation.about, about.orphaned else { return nil }
      let orphan = FileOrphan(
        microspaceID: id, conversation: conversation.id, path: about.path,
        package: conversation.package, stamp: conversation.stamp)
      if orphan.folder == folder { return orphan }
      guard folder == nil, let old = orphan.folder, let root else { return nil }
      var isDirectory: ObjCBool = false
      let there = FileManager.default.fileExists(
        atPath: root.appendingPathComponent(old).path, isDirectory: &isDirectory)
      return there && isDirectory.boolValue ? nil : orphan
    }
    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// The selected orphan's pane: its history, read from its files, with no agent behind
  /// it. Made when first shown, and kept for its row.
  func orphanPane(_ orphan: FileOrphan) -> ProtocolPane {
    if let pane = orphanPanes[orphan] { return pane }
    let pane = ProtocolPane()
    pane.composerNote = RepairWords.orphanComposerNote(candidates: candidates(of: orphan).count)
    orphanPanes[orphan] = pane
    if let microspace = store.microspace(orphan.microspaceID) {
      // A lost package agent's history is in its package, which macs doesn't read: the
      // window's harness has it.
      if orphan.package != nil, let root = microspace.url, let harness = windowHarness,
        let client = harness.packageClient, let location = harness.location(of: root)
      {
        Task { @MainActor in
          let outputs = await FileConversationHistory.outputs(
            conversation: orphan.stamp, microspace: location, via: client)
          for output in outputs { pane.transcript.apply(output) }
        }
      } else if let root = microspace.url {
        Task { @MainActor in
          let outputs = await FileConversationHistory.outputs(
            conversation: orphan.conversation, in: root)
          for output in outputs { pane.transcript.apply(output) }
        }
      } else if let client = remoteHarnessClient(microspace) {
        Task { @MainActor in
          let outputs = await FileConversationHistory.outputs(
            conversation: orphan.conversation, microspace: nil, via: client)
          for output in outputs { pane.transcript.apply(output) }
        }
      }
    }
    return pane
  }

  // MARK: Relinking

  /// Relinks `orphan` to `file`, a file of its microspace (a drop on the file's row, or
  /// the row's Relink to File… or Reattach to File…). A file with a conversation of its own
  /// asks which to keep (`relinkQuestion`) before anything changes, unless `orphan` is a
  /// lost package.
  func relink(_ orphan: FileOrphan, to file: URL) {
    guard let place = viewerPlace(of: file), place.microspace == orphan.microspaceID else {
      alert = AppAlert(
        title: orphan.failureTitle,
        message: "A file's agent relinks to a file of its own microspace.")
      return
    }
    relink(orphan, toPath: place.path)
  }

  /// Relinks `orphan` to the file at `path` of its microspace (a candidate of the harness's
  /// last search, or a file chosen): asks first when the file has an agent of its own.
  ///
  /// A lost package's Attach… is sent at once: `attach-agent` where the harness offers it
  /// (macs-15; a file that has an agent offers Detach It and Attach), else a `relink` with
  /// `replace: false` (001946), which moves the package beside the file and refuses a file
  /// that has an agent. Every harness does one or the other, so Attach… is always offered.
  func relink(_ orphan: FileOrphan, toPath path: String) {
    if orphan.package != nil {
      if offersAttach {
        sendAttach(
          attachSubject(of: orphan),
          to: FilePlace(microspaceID: orphan.microspaceID, path: path)
        ) { [weak self] in
          self?.forget(orphan)
          self?.refreshConversations(in: [orphan.microspaceID])
        }
        return
      }
      sendRelink(orphan, path: path, replace: false)
      return
    }
    if let existing = fileConversation(path: path, in: orphan.microspaceID) {
      relinkQuestion = RelinkQuestion(orphan: orphan, path: path, existing: existing.id)
      return
    }
    sendRelink(orphan, path: path, replace: false)
  }

  /// The answer to `relinkQuestion`: keep the orphan's conversation (it replaces the
  /// file's), keep the file's (nothing changes), or Cancel.
  func answerRelink(keepingOrphan: Bool) {
    guard let question = relinkQuestion else { return }
    relinkQuestion = nil
    if keepingOrphan { sendRelink(question.orphan, path: question.path, replace: true) }
  }

  func sendRelink(_ orphan: FileOrphan, path: String, replace: Bool) {
    guard let harness = windowHarness, let root = store.microspace(orphan.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      alert = AppAlert(
        title: orphan.failureTitle,
        message: "Relinking needs the window's harness, and this window has none.")
      return
    }
    harness.relink(
      conversation: orphan.stamp, location: location,
      path: path, replace: replace
    ) { [weak self] refusal in
      guard let self else { return }
      if let refusal {
        self.alert = AppAlert(title: orphan.failureTitle, message: refusal.message)
        return
      }
      self.forget(orphan)
      self.refreshConversations(in: [orphan.microspaceID])
    }
  }

  /// The row menu's Relink to File… (a lost package's Attach…): a file of the
  /// orphan's microspace, chosen in a picker starting in the folder its file was in.
  func chooseRelinkTarget(for orphan: FileOrphan) {
    guard let root = store.microspace(orphan.microspaceID)?.url else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = root.appendingPathComponent(orphan.folder ?? "")
    panel.message = "Choose the file “\(orphan.name)”'s agent is about now"
    panel.prompt = orphan.package == nil ? "Relink" : Self.attachPrompt
    guard FolderPanel.run(panel) == .OK, let url = panel.url else { return }
    relink(orphan, to: url)
  }
}

/// An orphaned file conversation: its file is gone and nothing matched it
/// (`meta.json`'s `about.orphaned`). Shown, readable, not startable, until relinked.
struct FileOrphan: Hashable, Sendable {
  let microspaceID: MicroSpace.ID
  /// The conversation's directory name.
  let conversation: String
  /// Where its file was, relative to the microspace's root.
  let path: String
  /// Its package (`notes.md.agent`, from the microspace root) when it is a package's lost
  /// agent (fx-microprotocol 6.11.0); nil for one in the old store.
  let package: String?

  /// The file's name.
  var name: String { (path as NSString).lastPathComponent }
  /// The row's title: a lost package's says so, `notes.md (lost)`.
  var title: String { package == nil ? name : AgentPackageNotice.lost.displayName(of: name) }
  /// A refused relink's alert title: a lost package is attached, an old-store orphan
  /// relinked.
  var failureTitle: String {
    package == nil ? "Couldn’t relink “\(name)”" : AppModel.attachFailureTitle(name)
  }
  /// The folder its file was in, in `WorkdirTree`'s form; nil for the root.
  var folder: String? { WorkdirTree.key((path as NSString).deletingLastPathComponent) }

  /// Its true stamp, what the harness's requests go by: a lost package's id is its path, so
  /// its stamp is the one listed beside it (`Conversation.listedStamp`).
  let stamp: String

  init(
    microspaceID: MicroSpace.ID, conversation: String, path: String, package: String? = nil,
    stamp: String? = nil
  ) {
    self.microspaceID = microspaceID
    self.conversation = conversation
    self.path = path
    self.package = package
    self.stamp = stamp ?? Conversation.stamp(of: conversation)
  }

  /// What its row carries when dragged onto a file's: tagged JSON, so no other text
  /// dropped there reads as one.
  var dragText: String {
    var object = [
      "fx-macroscope": Self.dragTag, "microspace": microspaceID,
      "conversation": conversation, "path": path,
    ]
    if let package {
      object["package"] = package
      object["stamp"] = stamp
    }
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }

  init?(dragText: String) {
    guard
      let object = try? JSONSerialization.jsonObject(with: Data(dragText.utf8)) as? [String: String],
      object["fx-macroscope"] == Self.dragTag, let microspace = object["microspace"],
      let conversation = object["conversation"], let path = object["path"]
    else { return nil }
    self.init(
      microspaceID: microspace, conversation: conversation, path: path,
      package: object["package"], stamp: object["stamp"])
  }

  static let dragTag = "orphaned-file-conversation"
}

/// Relinking to a file that has a conversation already: which to keep.
struct RelinkQuestion: Equatable {
  let orphan: FileOrphan
  let path: String
  /// The file's own conversation.
  let existing: String
}

/// A file conversation's history read from its files, for a transcript with no MICA: an
/// orphan's.
enum FileConversationHistory {
  /// How many entries are read at most: as many as a replay keeps.
  static let cap = 300

  /// The replay outputs of `conversation` (a stamp or a directory name) of the
  /// microspace at `root`, read off the main actor; none when there is no conversation
  /// yet, or it can't be read.
  static func outputs(conversation: String?, in root: URL) async -> [MicaOutput] {
    guard let conversation, !conversation.isEmpty else { return [] }
    return await Task.detached(priority: .userInitiated) {
      read(conversation: conversation, in: root)
    }.value
  }

  /// The replay outputs of `conversation` of a remote microspace, got from its harness
  /// with `conversation-history` (`microspace` is its location there): pages, newest
  /// first, until `cap` entries are held or there are no more. None when the harness
  /// refuses or can't be reached (no conversation yet reads as none). When older
  /// entries remain, `omitted` says at least one.
  static func outputs(
    conversation: String?, microspace: String?, via client: HarnessClient,
    pageSize: Int = 100
  ) async -> [MicaOutput] {
    guard let conversation, !conversation.isEmpty else { return [] }
    var entries: [MicaRecordEntry] = []
    var cursor: String?
    var more = false
    repeat {
      let result = await client.conversationHistory(
        conversation: conversation, microspace: microspace, before: cursor,
        limit: min(pageSize, cap - entries.count))
      guard case .success(let page) = result else { return [] }
      entries = page.entries.compactMap(SegmentHistory.entry(json:)) + entries
      cursor = page.before
      more = page.more
    } while more && cursor != nil && entries.count < cap
    return SegmentHistory.outputs(
      entries: entries, conversation: Conversation.stamp(of: conversation),
      omitted: more ? 1 : 0)
  }

  static func read(
    conversation: String, in root: URL, fileManager: FileManager = .default
  ) -> [MicaOutput] {
    let convos = AnonymousMacroSpace.conversationsDirectory(of: root, fileManager: fileManager)
    let stamp = Conversation.stamp(of: conversation)
    let names = (try? fileManager.contentsOfDirectory(atPath: convos.path)) ?? []
    guard let name = names.first(where: { Conversation.stamp(of: $0) == stamp }),
      let segment = ConversationIndex.newestSegment(
        in: convos.appendingPathComponent(name), fileManager: fileManager),
      let text = try? String(contentsOf: segment, encoding: .utf8)
    else { return [] }
    return SegmentHistory.outputs(segment: text, conversation: stamp, keeping: cap)
  }
}
