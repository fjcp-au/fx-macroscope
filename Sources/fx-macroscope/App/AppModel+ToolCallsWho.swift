import Foundation
import MacsModel

/// Who an agent is, as its Tool Calls say under the human's message (item 020349, `svg:664-671`):
/// "Working folder" and "Agent". A field the app doesn't know is nil, and its part then falls
/// back (the row's title for the address) or is left out.
struct ToolCallsWho: Equatable {
  /// `CODE/NAME`, as other agents mail it.
  var address: String?
  /// Its role name (`designer`, `engineer`); nil for none or `other`.
  var role: String?
  /// `ToolCallsParts.workingFolder`'s words.
  var folder: String?
}

extension AppModel {
  /// Who the agent of `pane` is, for its Tool Calls.
  func toolCallsWho(of pane: ProtocolPane?) -> ToolCallsWho {
    toolCallsWho(ofSession: pane?.agentID)
  }

  /// Who the agent of session `id` is, for its Tool Calls; all nil for no session.
  func toolCallsWho(ofSession id: Session.ID?) -> ToolCallsWho {
    guard let id, let session = store.session(id) else { return ToolCallsWho() }
    let role = session.namedRole
    let folder = store.microspace(session.microspaceID)?.url.map {
      ToolCallsParts.workingFolder(microspace: $0.lastPathComponent, workdir: session.workdir, home: session.home)
    }
    return ToolCallsWho(address: agentAddress(of: session), role: role, folder: folder)
  }
}
