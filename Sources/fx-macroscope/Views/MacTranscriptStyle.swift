import MacsSharedCore

/// The transcript's style on the Mac: scopekit's `TranscriptStyle`, read by the AppKit
/// transcript (`StaticTranscriptStyle`) and set as SwiftUI's environment above the pane's
/// cards, the composer and the markdown document viewer (`MarkdownStyleEnvironment`).
///
/// The Mac has no text-size setting; the body size is the system body size (13 pt) and the
/// secondary size follows from it (`TranscriptStyle.secondarySize`).
enum MacTranscriptStyle {
  /// The transcript's body size, in points.
  static let bodySize: Double = 13

  static let style = TranscriptStyle(bodySize: bodySize)
}
