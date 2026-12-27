import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// The back and forward lists alone (backlog 20261121081842).
struct PlaceHistoryTests {
  let ms = MicroSpace.ID("ms")
  var a: Place { .agent(microspace: ms, conversation: "a") }
  var b: Place { .agent(microspace: ms, conversation: "b") }
  var c: Place { .agent(microspace: ms, conversation: "c") }
  var file: FilePlace { FilePlace(microspaceID: ms, path: "docs/plan.md") }

  private func history(_ places: Place...) -> PlaceHistory {
    var history = PlaceHistory()
    for place in places { history.visit(place) }
    return history
  }

  @Test func aVisitPushesTheCurrentPlaceAndClearsForward() {
    var history = history(a, b, c)
    #expect(history.back == [a, b] && history.current == c)
    #expect(history.goBack() == b)
    #expect(history.canGoForward)
    history.visit(.macromail)
    #expect(history.back == [a, b] && history.current == .macromail && history.forward.isEmpty)
  }

  @Test func theSamePlaceTwiceIsOneEntry() {
    let history = history(a, a, .macromail, .macromail)
    #expect(history.back == [a] && history.current == .macromail)
  }

  @Test func aFilesTabFlipReplacesTheCurrentEntry() {
    let history = history(a, .file(file, front: .viewer), .file(file, front: .editor))
    #expect(history.back == [a])
    #expect(history.current == .file(file, front: .editor))
  }

  @Test func backAndForwardStopAtTheEnds() {
    var history = history(a, b)
    #expect(history.goForward() == nil)
    #expect(history.goBack() == a)
    #expect(history.goBack() == nil)
    #expect(history.current == a && !history.canGoBack)
    #expect(history.goForward() == b)
    #expect(history.current == b && history.back == [a] && history.forward.isEmpty)
    var empty = PlaceHistory()
    #expect(empty.goBack() == nil && empty.goForward() == nil)
  }

  @Test func dropRemovesFromBackAndForwardCollapsingNeighbours() {
    var history = history(a, b, a, c)
    history.drop(b)
    #expect(history.back == [a] && history.current == c)
    var ahead = self.history(a, b, c, a)
    _ = ahead.goBack()
    _ = ahead.goBack()
    _ = ahead.goBack()
    #expect(ahead.current == a && ahead.forward == [b, c, a])
    ahead.drop(c)
    #expect(ahead.current == a && ahead.forward == [b, a])
  }

  @Test func droppingTheCurrentPlaceLeavesTheOneBeforeIt() {
    var history = history(a, b, c)
    history.drop(c)
    #expect(history.back == [a] && history.current == b && history.forward.isEmpty)
    var first = self.history(a, b)
    _ = first.goBack()
    first.drop(a)
    #expect(first.back.isEmpty && first.current == b && first.forward.isEmpty)
    var only = self.history(a)
    only.drop(a)
    #expect(only.current == nil && !only.canGoBack && !only.canGoForward)
  }

  @Test func droppingTheCurrentPlaceCollapsesItsNeighbours() {
    var history = history(a, b, a)
    _ = history.goBack()
    history.drop(b)
    #expect(history.back.isEmpty && history.current == a && history.forward.isEmpty)
  }

  @Test func droppingAFileDropsItWhateverItsTab() {
    var history = history(.file(file, front: .viewer), a)
    history.drop(.file(file, front: .editor))
    #expect(history.back.isEmpty && history.current == a)
  }

  @Test func theOldestEntriesDropPastTheLimit() {
    var history = PlaceHistory()
    for index in 0...(PlaceHistory.limit + 5) { history.visit(.agent(microspace: "ms", conversation: "\(index)")) }
    #expect(history.back.count == PlaceHistory.limit)
    #expect(history.back.first == .agent(microspace: "ms", conversation: "5"))
    #expect(history.current == .agent(microspace: "ms", conversation: "\(PlaceHistory.limit + 5)"))
  }

  @Test func aNewAgentNamedReplacesItsEntry() {
    let id = UUID()
    var history = history(b, .newAgent(id))
    history.visit(a, replacingCurrent: true)
    #expect(history.back == [b] && history.current == a)
  }
}
