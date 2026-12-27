import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The Claude account in an agent's chain (acct-macs-1, arch's item 022548; right after the
/// provider since 051920, in brackets since 085024, and only for Claude Code): the name only,
/// nothing when MICA leaves it out, and never without the provider.
@MainActor
@Suite struct AccountInfoLineTests {
  private func line(_ provider: String?, _ account: String?) -> String? {
    TranscriptStatus.trail(provider: provider, account: account, tier: "large")
  }

  private func chain(_ steps: String...) -> String {
    steps.joined(separator: StatusChain.separator)
  }

  @Test func theAccountFollowsTheProvider() {
    #expect(line("claude-code-opus", "work") == chain("claude-code-opus (work)", "large"))
    #expect(line("anthropic-opus", "work") == chain("anthropic-opus", "large"), "Claude Code's alone")
  }

  @Test func noAccountShowsTheProviderAlone() {
    #expect(line("claude-code-opus", nil) == chain("claude-code-opus", "large"))
    #expect(line("claude-code-opus", "") == chain("claude-code-opus", "large"))
    #expect(line(nil, "work") == "large", "never an account without its provider")
    #expect(TranscriptStatus.trail(provider: nil, account: nil, tier: nil) == nil)
  }

  /// The untrusted name, from the wire through the transcript to the chain: control
  /// characters dropped and cut to 32 characters by scopekit's decoder.
  @Test func anUntrustedNameArrivesCleanedAndCut() throws {
    let transcript = MicaTranscript()
    transcript.started()
    let hostile = #"{"type":"provider-changed","name":"claude-code","account":"w\u001b[31mo\u0007rk"}"#
    transcript.apply(.message(try #require(MicaMessage(line: hostile))))
    #expect(status(transcript) == "claude-code (w[31mork)")

    let long = String(repeating: "x", count: 50)
    let longLine = #"{"type":"provider-changed","name":"claude-code","account":"\#(long)"}"#
    transcript.apply(.message(try #require(MicaMessage(line: longLine))))
    #expect(status(transcript) == "claude-code (\(String(repeating: "x", count: 32)))")

    transcript.apply(.message(try #require(MicaMessage(line: #"{"type":"provider-changed","name":"anthropic"}"#))))
    #expect(status(transcript) == "anthropic", "a provider-changed without one clears it")
  }

  /// 163713 and 085024: the model from the wire through the transcript to the chain; the
  /// label shows, not MICA's display name; a later `provider-changed` without a model takes
  /// the label's.
  @Test func theLabelAndModelComeFromTheWire() throws {
    let transcript = MicaTranscript()
    transcript.started()
    let full =
      #"{"type":"provider-changed","name":"fireworks","display_name":"Fireworks","#
      + #""model":"accounts/fireworks/models/glm-5p3-flash","tier":"small"}"#
    transcript.apply(.message(try #require(MicaMessage(line: full))))
    #expect(status(transcript) == chain("fireworks", "small (glm-5p3-flash)"), "the label, not the display name")

    let older = #"{"type":"provider-changed","name":"claude-code/opus","account":"work"}"#
    transcript.apply(.message(try #require(MicaMessage(line: older))))
    #expect(status(transcript) == chain("claude-code (work)", "opus"), "an older MICA: the label's model")
  }

  private func status(_ transcript: MicaTranscript) -> String? {
    TranscriptStatus.trail(
      provider: transcript.provider, account: transcript.account, tier: transcript.tier,
      model: transcript.model)
  }
}
