import Foundation
import MacsModel
import MacsSharedCore

/// What the list's Working In column says for each row (item 102545): where a live agent
/// works, said from its home (`WorkingIn`), since its row stays at home. Every other row is
/// blank: files, folders, microspaces, shells, and an agent at home or not running.
extension AppModel {
  /// A row's Working In: the words, and the full path for the cell's help. Both end with `/`,
  /// as the suite writes a folder (the root's help too).
  struct WorkingInCell: Equatable {
    let words: String
    let path: String
  }

  /// The row's Working In, or nil for a blank cell. An agent that isn't running (nor run by
  /// the harness for mail) is blank, since its working directory is only its last.
  func listWorkingIn(of kind: SidebarItem.Kind) -> WorkingInCell? {
    guard case .session(let id) = kind, let session = store.session(id), session.kind == .microAgent,
      session.state.isLive || session.harnessRun != nil,
      let words = WorkingIn.words(package: session.package, home: session.home, cwd: session.workdir),
      let microspace = store.microspace(session.microspaceID)
    else { return nil }
    let root = microspace.displayPath
    let key = WorkdirTree.key(session.workdir)
    return WorkingInCell(words: words, path: key.map { root + "/" + $0 + "/" } ?? root + "/")
  }
}
