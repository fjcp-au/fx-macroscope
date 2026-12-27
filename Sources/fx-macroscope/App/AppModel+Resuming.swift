import Foundation
import MacroHarness
import MacsModel

/// The Resumer row and view (backlog `20261124110447`, UX wave 4): after a relaunch, what
/// the harness is resuming, as a row of its own at the end of column 0, opening a view of the
/// queue with Pause, Resume now and Skip. It replaced the strip at the top of the sidebar,
/// which took its height from the window. Since item 234044 (the human, 30 Nov) the row is
/// always there, saying there is nothing to resume while the queue lists nothing; it isn't
/// dimmed, and its icon says the queue's state (`NavState.resuming`, the navigation states
/// design). The harness
/// decides everything (fx-agents-arch's `docs/resume-after-relaunch-design.md`); scopekit's
/// `ResumeQueue` holds what it last said.
extension AppModel {
  /// The Resumer row's id in the selection: no session has it.
  static let resumingRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11D")!

  /// The window's harness's resume queue; nil without a harness.
  var resumeQueue: ResumeQueue? { windowHarness?.resumeQueue }

  /// The stamps of the microspace's conversations the queue holds queued or starting: no
  /// session runs them yet, and their rows read Starting (104435).
  func resumingStamps(in id: MicroSpace.ID) -> Set<String> {
    guard let harness = windowHarness, let queue = resumeQueue else { return [] }
    let entries = queue.snapshot.entries.filter {
      ($0.state == .queued || $0.state == .starting)
        && microspaceID(atHarnessLocation: $0.microspace, in: harness) == id
    }
    return Set(entries.map(\.stamp))
  }

  /// Whether the queue lists anything: false for an empty snapshot (nothing to resume, or
  /// the queue done), and before any snapshot. The row is dimmed then, and the list's foot
  /// drops its Resuming word.
  var showsResuming: Bool { resumeQueue?.showsStrip ?? false }

  /// The row's words when the queue lists nothing (item 234044).
  static let nothingToResume = "nothing to resume"

  /// The row's words beside its title: nil while the queue lists anything, else "nothing to
  /// resume". What a relaunch resumed is the audit trail's, not the Resumer's (item 051116).
  var resumingRowNote: String? { showsResuming ? nil : Self.nothingToResume }

  /// The row's help: its title (with the note while the queue lists nothing), then the
  /// resumer's rule, empty queue or not (item 085833).
  var resumingRowHelp: String { ResumingSidebarRow.help(note: resumingRowNote) }

  /// The row's badge: the entries still to come (queued, starting and held); nil when
  /// there are none (only skipped or failed ones listed).
  var resumingBadge: Int? { resumeQueue.flatMap { ResumingContent.badge(of: $0) } }

}
