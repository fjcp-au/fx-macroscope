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

  /// Passes of the sidebar list's `track()`.
  static var listPasses = 0

  /// `SidebarBuild`s made: each reads the harness's tree and works out the rows' frame.
  static var sidebarBuilds = 0

  /// Rows whose look the list worked out to see whether they changed (`rowsToRedraw`).
  static var listRowLooksRead = 0

  /// Rows the list reloaded, so their cells were made again.
  static var listRowsReloaded = 0

  /// Searches through the entries for a place notice's own place (`isPlaceUnderMessage`).
  static var placeSearches = 0

  /// What each list pass saw change (`ListPassSnapshot`): a name for each cause, and how
  /// often; a pass that saw nothing change counts as `none`.
  static var passCauses: [String: Int] = [:]

  static func reset() {
    passCauses = [:]
    placeSearches = 0
    callDetailReads = 0
    latestCallReads = 0
    applyRuns = 0
    listPasses = 0
    sidebarBuilds = 0
    listRowLooksRead = 0
    listRowsReloaded = 0
  }
}
