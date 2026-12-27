import MicroProtocol

extension MicaMessage {
  /// A `prompt` as the tests need it.
  static func testPrompt(
    percent: Int = 0, provider: String = "", conversation: String = ""
  ) -> MicaMessage {
    .prompt(percent: percent, provider: provider, conversation: conversation)
  }
}
