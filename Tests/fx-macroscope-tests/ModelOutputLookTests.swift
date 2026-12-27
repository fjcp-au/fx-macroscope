import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope

/// What the Model Output panel draws (094509), from a transcript fed the wire's messages as
/// scopekit's own tests feed it.
@MainActor
struct ModelOutputLookTests {
  /// A transcript mid-turn; each message is applied a redraw interval apart, so it draws.
  @MainActor
  private final class Rig {
    let transcript = MicaTranscript()
    var clock = 100.0

    init() {
      transcript.started()
      transcript.streamClock = { [unowned self] in self.clock }
      transcript.bookStreamFlush = { _, _ in }
    }

    func apply(_ messages: MicaMessage...) {
      for message in messages {
        clock += MicaTranscript.streamRedrawInterval + 0.05
        transcript.apply(.message(message))
      }
    }
  }

  private func color(of text: String, in styled: NSAttributedString) throws -> NSColor? {
    let range = (styled.string as NSString).range(of: text)
    try #require(range.location != NSNotFound, "\(text) is in the text")
    return styled.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
  }

  @Test func theTurnShowsAHeadingDimmedThinkingTheReplyAndAToolLine() throws {
    let rig = Rig()
    rig.apply(
      .thinkingDelta(text: "Let me look."), .answerDelta(text: "Looking."),
      .answer(text: "Looking."),
      .toolBanner(name: "read-file", args: "", attention: .plain),
      .answerDelta(text: "Done."))
    let styled = ModelOutputLook.styled(of: rig.transcript)
    #expect(styled.string.hasPrefix("Model — "))
    #expect(styled.string.contains("Let me look."))
    #expect(styled.string.contains("\(ModelOutputLook.toolMark)read-file\n"))
    #expect(try color(of: "Let me look.", in: styled) == .secondaryLabelColor)
    #expect(try color(of: "Looking.", in: styled) == .labelColor)
    #expect(try color(of: "read-file", in: styled) == .tertiaryLabelColor)
    #expect(styled.string == ModelOutputLook.text(of: rig.transcript))
  }

  @Test func aTextTheCapCutStartsWithTheCutNote() throws {
    let rig = Rig()
    rig.apply(.thinkingDelta(text: String(repeating: "x", count: ModelOutput.capBytes + 1000)))
    let styled = ModelOutputLook.styled(of: rig.transcript)
    #expect(styled.string.contains(ModelOutput.cutNote))
    #expect(try color(of: ModelOutput.cutNote, in: styled) == .secondaryLabelColor)
  }

  @Test func aTranscriptWithNoOutputGivesTheEmptyWords() {
    let rig = Rig()
    #expect(ModelOutputLook.styled(of: rig.transcript).string == ModelOutputLook.emptyWords)
  }
}
