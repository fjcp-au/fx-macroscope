import AppKit
import MacroHarness
import MacsModel

/// New Microspace… (fx-macroharness 1.6.0's `make-microspace`; arch's backlog
/// `20261111054116-make-folder-a-microspace`, the human's answers of 12 Nov): a folder of
/// the macrospace, existing or made in the picker, becomes a microspace with its
/// microbox, through the window's harness, so the phone can do the same. File › New
/// Microspace… picks from the macrospace's root, a root or folder row's context menu
/// from that folder. A sheet then asks for the mail address, prefilled with the
/// harness's default and editable. The picker takes only folders within the macrospace;
/// the harness checks everything else, and the sheet shows its refusal as it is.
extension AppModel {
  /// The sheet's state while it's open: the folder, the address as typed, and how the
  /// last try went.
  struct MicrospaceMaking: Identifiable, Equatable {
    let folder: URL
    var address: String
    /// The harness's refusal of the last try, shown as it is; nil before one.
    var refusal: String?
    /// A try is with the harness: the sheet waits.
    var isMaking = false

    var id: String { folder.path }
    var name: String { folder.lastPathComponent }
  }

  /// New Microspace… applies: a macrospace window with its harness (tests and `swift
  /// run` run none).
  var canMakeMicrospaces: Bool { macrospace != nil && windowHarness != nil }

  /// New Microspace…: a folder picker rooted at `folder` (nil: the macrospace's root),
  /// with New Folder, then the sheet for the folder picked.
  func newMicrospaceWithPicker(in folder: URL? = nil) {
    guard canMakeMicrospaces, let macrospace else { return }
    let panel = NSOpenPanel()
    panel.title = "New Microspace"
    panel.message = "Choose or make a folder in the \(macrospace.name) macrospace: it becomes a microspace."
    panel.prompt = "Choose"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = folder ?? macrospace.root
    guard FolderPanel.run(panel) == .OK, let picked = panel.url else { return }
    beginMakingMicrospace(at: picked)
  }

  /// `folder` as the macrospace has it (below its root, symlinks resolved as the
  /// root was), or nil when it isn't within the macrospace.
  func macrospaceFolder(_ folder: URL) -> URL? {
    guard let root = macrospace?.root.standardizedFileURL else { return nil }
    let base = root.path == "/" ? "/" : root.path + "/"
    for candidate in [folder.standardizedFileURL, folder.standardizedFileURL.resolvingSymlinksInPath()]
    where candidate.path == root.path || candidate.path.hasPrefix(base) {
      return candidate
    }
    return nil
  }

  /// Opens the sheet for `folder`, its address prefilled with the harness's default. A
  /// folder outside the macrospace is refused here, with an alert.
  func beginMakingMicrospace(at folder: URL) {
    guard canMakeMicrospaces else { return }
    guard let folder = macrospaceFolder(folder) else {
      alert = AppAlert(
        title: "Not in this macrospace",
        message: "\(folder.path) isn't in \(macrospace?.name ?? "this macrospace"): only its own folders can become its microspaces.")
      return
    }
    microspaceMaking = MicrospaceMaking(
      folder: folder,
      address: HarnessMicrospace.defaultAddress(forFolderNamed: folder.lastPathComponent))
  }

  func cancelMakingMicrospace() {
    microspaceMaking = nil
  }

  /// The sheet's button: asks the harness. Made, the sheet closes and the window walks
  /// again, selecting the new microspace's row; refused, the sheet says why.
  func makeMicrospace() {
    guard var making = microspaceMaking, !making.isMaking, let harness = windowHarness else {
      return
    }
    let address = making.address.trimmingCharacters(in: .whitespacesAndNewlines)
    making.isMaking = true
    making.refusal = nil
    microspaceMaking = making
    let folder = making.folder
    harness.makeMicrospace(at: folder, address: address.isEmpty ? nil : address) {
      [weak self] outcome in
      guard let self, self.microspaceMaking?.folder == folder else { return }
      switch outcome {
      case .made:
        self.microspaceMaking = nil
        self.refresh()
        // Its row, shown and selected: the folders on the way to it opened.
        let id = MicroSpace(url: folder).id
        guard self.store.microspace(id) != nil, let key = self.microspaceKey(id) else { return }
        for key in self.treeKeys(down: id) where !self.isExpanded(key) {
          self.setExpanded(key, true)
        }
        self.selectTreeRow(key)
      case .refused(let message):
        self.microspaceMaking?.isMaking = false
        self.microspaceMaking?.refusal = message
      }
    }
  }
}
