import MacsSharedCore
import MicroProtocol
import Observation

/// Where each conversation's transcript was left, for the app's life (fx-agents-arch
/// `2026-11-27-scroll-position-memory-design.md`): a transcript's controller saves its
/// place when its pane is torn down and finds it again when a pane for the same
/// conversation is built, even over a rebuilt transcript (`TranscriptPlace` names entries
/// by time). Hiding and showing a pane keeps its place as before, without this.
///
/// Also the calls waiting to be shown (`2026-11-27-audit-call-link-design.md`): the
/// Auditor's "Show in Transcript" and "Show in Tool Calls" (design 133730) record one
/// before they select the conversation, and the transcript's controller takes it when it is
/// built or, already built, when it sees the change. A pending reveal wins over a
/// remembered place.
@MainActor
@Observable
final class TranscriptPlaces {
  static let shared = TranscriptPlaces()

  /// The places, most recent kept (`PlaceMemory`'s capacity); not observed.
  @ObservationIgnored let memory: PlaceMemory<TranscriptPlace>
  /// The call each conversation is to show next, by its key.
  private(set) var reveals: [PlaceKey: CallLink] = [:]

  init(capacity: Int = 200) {
    memory = PlaceMemory(capacity: capacity)
  }

  /// The key of a conversation's place: its microspace and its stamp.
  nonisolated static func key(_ layout: AgentLayoutKey) -> PlaceKey {
    PlaceKey(scope: layout.microspace, item: layout.stamp)
  }

  /// Shows `callID` in the conversation `key` when its transcript is next built or seen;
  /// with `toolCalls`, the agent's Tool Calls tab then opens at it too.
  func reveal(_ callID: String, in key: PlaceKey, toolCalls: Bool = false) {
    reveals[key] = CallLink(callID: callID, toolCalls: toolCalls)
  }

  /// The call waiting for `key`, taken: nil when there is none.
  ///
  /// With none waiting it leaves `reveals` untouched: a `removeValue` on an observed
  /// property fires observation even when the key is absent, and every transcript pane
  /// watches this one shared table and takes from it when woken, so a no-op take kept
  /// the panes waking each other and spun the main thread at 100% CPU.
  func takeReveal(for key: PlaceKey) -> CallLink? {
    guard reveals[key] != nil else { return nil }
    return reveals.removeValue(forKey: key)
  }

  /// Whether a call waits for `key`; read inside observation, so a new one is seen.
  func hasReveal(for key: PlaceKey) -> Bool { reveals[key] != nil }
}

/// A call waiting to be shown in a transcript, and whether its Tool Calls tab opens at it
/// once the transcript finds it (the Auditor's "Show in Tool Calls").
struct CallLink: Equatable, Sendable {
  let callID: String
  var toolCalls = false
}

/// Where each file was left in a viewer or the editor, for the app's life (the same
/// design): a web viewer's scroll and zoom (`ViewerWebController.currentPlace()`), saved
/// as it closes and restored as it opens; the editor's first visible line, as the
/// character offset of its start.
@MainActor
enum ViewerPlaces {
  static let memory = PlaceMemory<ViewerPlace>()
  static let editors = PlaceMemory<Int>()

  /// The key of a file's place: its microspace and its path.
  nonisolated static func key(microspace: String, path: String) -> PlaceKey {
    PlaceKey(scope: microspace, item: path)
  }
}
