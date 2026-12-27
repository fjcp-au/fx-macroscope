import Testing

@testable import fx_macroscope

/// The approval card's words, from mockup section 5 (162410).
@MainActor
struct ApprovalCardWordsTests {
  @Test func severalCommandsAreHeadedOneOfN() {
    #expect(ApprovalCard.commandCaption(index: 0, of: 2) == "Command 1 of 2")
    #expect(ApprovalCard.commandCaption(index: 1, of: 2) == "Command 2 of 2")
  }

  @Test func theCommentFieldSaysItIsSentWithTheAnswer() {
    #expect(ApprovalCard.commentPlaceholder == "Comment, sent with your answer (optional)")
  }
}
