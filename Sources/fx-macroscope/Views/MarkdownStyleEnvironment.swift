import MacsSharedSwiftUI
import MacsSharedCore
import SwiftUI

/// The Mac's text style for what SwiftUI still draws with scopekit's blocks: the agent
/// pane's cards and composer, and the markdown document viewer. The values are
/// `MacTranscriptStyle`'s; the run renderer keeps the pointing-hand cursor over a link
/// (`LinkedText`). The transcript itself is AppKit and reads none of this.
extension MacTranscriptStyle {
  /// Draws a paragraph's segments as `LinkedText` (the link cursor, and the document
  /// viewer's anchor predicate through `\.linkIsActive`).
  static var runRenderer: TranscriptRunRenderer {
    TranscriptRunRenderer { segments in
      AnyView(LinkedText(segments: segments.map { (text: $0.text, link: $0.link) }))
    }
  }
}

extension View {
  /// Gives the view the Mac's transcript style and run renderer.
  func macTranscriptStyle() -> some View {
    environment(\.transcriptStyle, MacTranscriptStyle.style)
      .environment(\.transcriptRunRenderer, MacTranscriptStyle.runRenderer)
  }
}
