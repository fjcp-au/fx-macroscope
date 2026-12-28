import Foundation

/// Plain counts of work done, one increment at each site, in every build (140642). The replay
/// benchmark reads them: the same replay does the same work on any machine, so a count says
/// whether work came back where a CPU time is too noisy to say.
@MainActor
enum WorkCounts {
  /// `transcript.callDetail(forEntry:)` reads made by the transcript's rebuild.
  static var callDetailReads = 0

  /// `transcript.latestCall` reads made by the transcript's rebuild.
  static var latestCallReads = 0

  /// Rebuild passes of the transcript's `apply()` (those past the streaming-delta shortcut).
  static var applyRuns = 0

  static func reset() {
    callDetailReads = 0
    latestCallReads = 0
    applyRuns = 0
  }
}
