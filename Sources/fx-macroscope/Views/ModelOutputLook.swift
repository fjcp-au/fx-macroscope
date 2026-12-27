import AppKit
import MicroProtocol

/// The words and text of Model Output (094509, fx-agents-arch's
/// `2026-12-10-074312-working-indicator-shows-model-stream-design.md`): the model's thinking
/// and reply so far, in the agent's detail panel, picked by a click on the working row.
/// Scopekit holds the text (`MicaTranscript.modelOutput`); this only draws it.
enum ModelOutputLook {
  /// The panel's title while Model Output is picked (title style: it names a place).
  static let title = "Model Output"
  /// The working row's menu item (title style: it acts).
  static let showTitle = "Show Model Output"
  /// The panel's words when the agent has sent nothing yet.
  static let emptyWords = "No model output yet"
  /// The panel's label over the text, in the other parts' label style (sentence style: it
  /// describes).
  static let label = "Thinking and reply"
  /// The band's icon: the working row's sparkle, as an SF Symbol.
  static let sparkleSymbol = "sparkle"
  /// What the tool lines start with.
  static let toolMark = "→ "

  /// The pane's accessibility title: `engineer · Model Output`.
  static func title(agent: String) -> String {
    agent.isEmpty ? title : "\(agent) · \(title)"
  }

  /// The text as the panel shows it: plain, the same characters as `styled(of:)`.
  @MainActor static func text(of transcript: MicaTranscript?) -> String {
    styled(of: transcript).string
  }

  /// The heading line, then the turn so far in order: thinking in the secondary color, the
  /// reply in the primary one, and a dimmed `→ tool` line where each call came.
  @MainActor static func styled(of transcript: MicaTranscript?) -> NSAttributedString {
    let font = StaticTranscriptStyle.body
    func attributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
      [.font: font, .foregroundColor: color]
    }
    guard let output = transcript?.modelOutput, !output.isEmpty else {
      return NSAttributedString(string: emptyWords, attributes: attributes(.secondaryLabelColor))
    }
    let result = NSMutableAttributedString(
      string: output.state.heading, attributes: attributes(.labelColor))
    if output.cut {
      result.append(
        NSAttributedString(
          string: "\n\n" + ModelOutput.cutNote, attributes: attributes(.secondaryLabelColor)))
    }
    result.append(NSAttributedString(string: "\n\n", attributes: attributes(.labelColor)))
    var atLineStart = true
    for part in output.parts {
      switch part.kind {
      case .thinking:
        atLineStart = part.text.last == "\n" || (part.text.isEmpty && atLineStart)
        result.append(
          NSAttributedString(string: part.text, attributes: attributes(.secondaryLabelColor)))
      case .reply:
        atLineStart = part.text.last == "\n" || (part.text.isEmpty && atLineStart)
        result.append(NSAttributedString(string: part.text, attributes: attributes(.labelColor)))
      case .tool:
        // A tool line stands alone: a line break before it unless the text is at one.
        let line = (atLineStart ? "" : "\n") + toolMark + part.text + "\n"
        result.append(
          NSAttributedString(string: line, attributes: attributes(.tertiaryLabelColor)))
        atLineStart = true
      }
    }
    return result
  }
}
