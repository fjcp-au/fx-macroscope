import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The composer's Tab completion (item 125656): a command line's first word completes from the
/// agent's commands and FXMacroscope's own, its second from the command's values, and nothing
/// else on any line completes.
@MainActor
struct SlashCompletionTests {
  private let ui = MicaHelloUI(
    completions: ["remember", "rename", "restart", "provider", "agent-wake"],
    arguments: [
      "provider": ["default", "anthropic"], "agent-wake": ["current", "engineer", "reviewer"],
    ])

  private func at(_ text: String, _ ui: MicaHelloUI? = nil) -> [String] {
    SlashCompletion.candidates(in: text, caret: (text as NSString).length, ui: ui ?? self.ui)
  }

  @Test("/re lists the three commands it starts")
  func commandPrefix() {
    #expect(at("/re") == ["/remember", "/rename", "/restart"])
    #expect(at("/ren") == ["/rename"])
  }

  @Test("FXMacroscope's own commands come after the agent's")
  func scopeCommands() {
    #expect(at("/view-wr") == ["/view-wrap-off", "/view-wrap-on"])
    #expect(at("/view-wr", MicaHelloUI()) == ["/view-wrap-off", "/view-wrap-on"])
  }

  @Test("the second word completes from the command's values")
  func argument() {
    #expect(at("/provider d") == ["default"])
    #expect(at("/agent-wake e") == ["engineer"])
    #expect(at("/agent-wake ") == ["current", "engineer", "reviewer"])
    #expect(at("/view-layout t") == ["tabs"])
  }

  @Test("spaces before the / complete as a line without")
  func leadingSpaces() {
    #expect(at("  /ren") == ["/rename"])
  }

  @Test("off a command line, and past its second word, nothing")
  func offACommandLine() {
    #expect(at("re").isEmpty)
    #expect(at("please re").isEmpty)
    #expect(at("say /re").isEmpty)
    #expect(at("/provider default x").isEmpty)
    #expect(SlashCompletion.word(in: "hello", caret: 5) == nil)
  }

  @Test("with the caret mid-word, the range runs to the word's end; the typed part to the caret")
  func midWordRange() {
    let word = SlashCompletion.word(in: "/rename now", caret: 3)
    #expect(word?.range == NSRange(location: 0, length: 7), "all of /rename")
    #expect(word?.typed == "/re")
    let next = SlashCompletion.word(in: "/re\n/x", caret: 2)
    #expect(next?.range == NSRange(location: 0, length: 3), "the line's end stops it")
  }

  @Test("the word runs from its start, / included, to the caret at its end")
  func wordRange() {
    let word = SlashCompletion.word(in: "line one\n/ren", caret: 13)
    #expect(word?.range == NSRange(location: 9, length: 4))
    #expect(word?.command == nil)
    let argument = SlashCompletion.word(in: "/Provider an", caret: 12)
    #expect(argument?.range == NSRange(location: 10, length: 2))
    #expect(argument?.command == "/provider")
  }
}
