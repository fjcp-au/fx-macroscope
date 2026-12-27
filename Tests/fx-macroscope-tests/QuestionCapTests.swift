import Foundation
import Testing

@testable import fx_macroscope

/// macs-4: the question card's question is as tall as its text, up to a third of the
/// pane, then scrolls inside the card.
struct QuestionCapTests {
  @Test func theCapIsAThirdOfThePane() {
    #expect(QuestionCap.cap(paneHeight: 900) == 300)
  }

  @Test func aShortPaneStillGetsTheLeastCap() {
    #expect(QuestionCap.cap(paneHeight: 150) == QuestionCap.minimumCap)
  }

  @Test func anUnmeasuredPaneGetsAThirdOf600() {
    #expect(QuestionCap.cap(paneHeight: 0) == 200)
  }

  @Test func aShortQuestionKeepsItsHeightAndALongOneStopsAtTheCap() {
    #expect(QuestionCap.height(content: 40, max: 300) == 40)
    #expect(QuestionCap.height(content: 1200, max: 300) == 300)
  }
}
