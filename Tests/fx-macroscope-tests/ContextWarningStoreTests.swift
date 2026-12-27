import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// The store keeps an agent's context figures for the row's warning (004435).
@MainActor
struct ContextWarningStoreTests {
  @Test func theStoreKeepsTheContextFiguresAndTheRuleReadsThem() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/macs-context/ms"))
    let id = try #require(store.addSession(to: space.id)).id
    store.recordContext(id, tokens: 134_000, maxTokens: 100_000)
    #expect(store.session(id)?.contextTokens == 134_000)
    #expect(store.session(id)?.contextMaxTokens == 100_000)
    let session = try #require(store.session(id))
    #expect(
      ContextWarning(tokens: session.contextTokens, maxTokens: session.contextMaxTokens)?.detail
        == "Context 134k (max 100k)")
    store.recordContext(id, tokens: 80_000, maxTokens: 100_000)
    let under = try #require(store.session(id))
    #expect(ContextWarning(tokens: under.contextTokens, maxTokens: under.contextMaxTokens) == nil)
  }
}
