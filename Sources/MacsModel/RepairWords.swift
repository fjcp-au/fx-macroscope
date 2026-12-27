import Foundation
import MicroProtocol

/// The words for re-pairing (fx-macroharness 1.110.0's `repair`; fx-agents-macroscope's
/// `agent-target-repairing-design.md`): what an orphan or a moved folder says about itself,
/// and what a refused `repair` means, in words for the human.
///
/// A refusal's `reason` is compared as a string, never switched on as one enum: the harness
/// shares `not-found` and `held-elsewhere` between `relink` and `repair`, and this app's own
/// `RelinkReason` would otherwise stand for half of them. A code not listed here (and none
/// at all, from an older harness) is shown as the harness's own message.
package enum RepairWords {
  /// What a pane says of an orphaned file: how many files look like it.
  package static func orphan(candidates: Int) -> String {
    switch candidates {
    case 0: "The file isn't there, and nothing looks like it."
    case 1: "The file isn't there. 1 file looks like it."
    default: "The file isn't there. \(candidates) files look like it."
    }
  }

  /// The composer's note under an orphan's transcript.
  package static func orphanComposerNote(candidates: Int) -> String {
    candidates == 0
      ? "This file's agent is orphaned: look again or relink it to a file to talk to it"
      : "This file's agent is orphaned: choose one of the files that look like it, or relink it, to talk to it"
  }

  /// A folder conversation's proposal: the folder its folder may have become.
  package static func proposal(path: String) -> String {
    "The folder may have moved to \(Workdir.shown(path))"
  }

  /// What a folder conversation says when its folder is gone and nothing is proposed.
  package static func folderMissing(workdir: String?) -> String {
    "Its folder \(Workdir.shown(workdir ?? "")) isn't there."
  }

  /// What a refused `repair` means. `folder` is whether the conversation is a folder's
  /// rather than a file's. These are outcomes, not faults: the pane shows them as a note.
  package static func refusal(reason: String?, message: String, folder: Bool) -> String {
    switch reason {
    case "held-elsewhere":
      "A session is using this agent now, and a running session is never re-paired. Look again when it has ended."
    case "not-an-orphan":
      folder ? "The folder is there: nothing to repair." : "The file is linked: nothing to repair."
    case "no-match":
      folder ? "No folder matches it." : "Nothing looks like the file."
    case "proposed":
      "A folder looks like it, but only by the names in it: check the proposal."
    case "several-matches":
      "Several files look like it, and none can be chosen for you: pick one of the files listed."
    case "search-limit":
      "The search stopped at its limits before it had looked everywhere. Look again, or relink it to a file."
    case "not-found":
      "The harness doesn't know this conversation."
    default:
      message
    }
  }

  /// Whether the refusal changed what is on disk (`candidates`, `cwd_proposal`), so the
  /// conversations are read again to show it.
  package static func refusalChangesRecord(reason: String?) -> Bool {
    switch reason {
    case "proposed", "several-matches", "search-limit", "no-match", "not-an-orphan": true
    default: false
    }
  }

  /// What a `repair` that paired says (`relinked`'s `path`: the file's, or the folder's).
  package static func paired(path: String, folder: Bool) -> String {
    folder ? "The folder is now \(Workdir.shown(path))" : "The file is now \(path)"
  }
}
