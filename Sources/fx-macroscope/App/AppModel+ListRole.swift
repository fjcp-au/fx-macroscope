import Foundation
import MacsModel

/// What the list's Role column says for each row (item 133221): an agent's role name as its
/// summary sends it (`leadarch`, `coordinator`, `engineer`, ...), as written. Blank for `other`
/// or no role, and for every row that isn't an agent: microspaces, folders, files, shells.
extension AppModel {
  /// The row's Role, or nil for a blank cell.
  func listRole(of kind: SidebarItem.Kind) -> String? {
    guard case .session(let id) = kind, let session = store.session(id), session.kind == .microAgent
    else { return nil }
    return session.namedRole
  }
}

extension Session {
  /// Its role name as shown (the list's Role column, Tool Calls' Agent line): nil for no role,
  /// an empty one, or `other`.
  var namedRole: String? {
    guard let role, !role.isEmpty, role != "other" else { return nil }
    return role
  }
}
