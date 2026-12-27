import Testing

@testable import fx_macroscope

/// 004435: the row's flag is a pure function of `tokens` and `max_tokens`.
struct ContextWarningTests {
  @Test func overTheMaximumWarns() {
    #expect(ContextWarning(tokens: 134_000, maxTokens: 100_000)?.detail == "Context 134k (max 100k)")
  }

  @Test func underTheMaximumDoesNot() {
    #expect(ContextWarning(tokens: 80_000, maxTokens: 100_000) == nil)
  }

  @Test func exactlyAtTheMaximumDoesNot() {
    #expect(ContextWarning(tokens: 100_000, maxTokens: 100_000) == nil)
  }

  @Test func oneOverWarns() {
    #expect(ContextWarning(tokens: 100_001, maxTokens: 100_000) != nil)
  }

  @Test func aFigureNeverSeenGivesNone() {
    #expect(ContextWarning(tokens: nil, maxTokens: 100_000) == nil)
    #expect(ContextWarning(tokens: 134_000, maxTokens: nil) == nil)
  }

  @Test func anEstimateNeverWarns() {
    #expect(ContextWarning(tokens: 134_000, maxTokens: 100_000, estimate: true) == nil)
  }

  @Test func aMaximumOfZeroIsOff() {
    #expect(ContextWarning(tokens: 134_000, maxTokens: 0) == nil)
  }
}
