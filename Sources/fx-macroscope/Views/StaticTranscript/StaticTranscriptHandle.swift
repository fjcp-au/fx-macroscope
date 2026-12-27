import AppKit

/// What the static transcript's controller shares with its container
/// (`TranscriptContainerView`): Jump to Latest's `follow()`.
@MainActor
final class StaticTranscriptHandle {
  weak var controller: StaticTranscriptController?

  /// Back to the live end, following.
  func follow() { controller?.follow() }
}
