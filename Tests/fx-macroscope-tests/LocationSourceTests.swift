import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// The Mac's place source (the agent-location design): an offer asks once, Use It tells
/// every harness and is saved, Not This Device is remembered, the same offer from several
/// windows asks once, and the trail's place rows have their symbol.
@MainActor
struct LocationSourceTests {
  private let phone = PlaceDevice(id: "A1", name: "iPhone 17 Pro")
  private let newPhone = PlaceDevice(id: "B2", name: "iPhone 18")

  private final class Calls {
    var asked: [PlaceDevice] = []
    var told: [String?] = []
  }

  private static func source(answer: Bool, calls: Calls) throws -> (
    LocationSource, MacroSpaceSettings
  ) {
    let defaults = try #require(UserDefaults(suiteName: "location-source-\(UUID())"))
    let settings = MacroSpaceSettings(defaults: defaults)
    let source = LocationSource(settings: settings)
    source.ask = { calls.asked.append($0); return answer }
    source.tell = { calls.told.append($0) }
    return (source, settings)
  }

  /// Lets the question's task finish.
  private static func settle(_ source: LocationSource) async {
    for _ in 0..<50 where source.asking != nil || !source.waiting.isEmpty { await Task.yield() }
    await Task.yield()
  }

  @Test func useItMakesTheSourceTellsTheHarnessesAndSaves() async throws {
    let calls = Calls()
    let (source, settings) = try Self.source(answer: true, calls: calls)
    source.offered(phone)
    source.offered(phone)  // the same offer from another window
    await Self.settle(source)
    #expect(calls.asked == [phone])
    #expect(calls.told == ["A1"])
    #expect(source.state.source == phone)
    #expect(settings.placeSource == phone)
    source.offered(phone)
    await Self.settle(source)
    #expect(calls.asked == [phone])
  }

  @Test func notThisDeviceIsRememberedAndTellsNothing() async throws {
    let calls = Calls()
    let (source, settings) = try Self.source(answer: false, calls: calls)
    source.offered(newPhone)
    await Self.settle(source)
    source.offered(newPhone)
    await Self.settle(source)
    #expect(calls.asked == [newPhone])
    #expect(calls.told.isEmpty)
    #expect(settings.placeDeclined == [newPhone])
    #expect(LocationSource(settings: settings).state.declined == [newPhone])
  }

  @Test func stopUsingTellsEveryHarnessNone() throws {
    let calls = Calls()
    let (source, settings) = try Self.source(answer: true, calls: calls)
    source.use(phone)
    source.stopUsing()
    #expect(calls.told == ["A1", nil])
    #expect(settings.placeSource == nil)
    #expect(source.state.agentsSee == "Nothing: no iPhone is the source")
  }

  /// The Source radio list (loc-c): a click on another device's row tells the harnesses and
  /// saves; None stops; the chosen row does nothing.
  @Test func aSourceRowsClickChoosesAndTheChosenRowDoesNothing() async throws {
    let calls = Calls()
    let (source, settings) = try Self.source(answer: false, calls: calls)
    source.use(phone)
    source.offered(newPhone)
    await Self.settle(source)
    func row(_ id: String) -> LocationPanePresentation.SourceRow? {
      LocationPanePresentation.rows(source.state).first { $0.id == "location-source:" + id }
    }
    #expect(row("A1")?.action == nil)
    source.choose(row("A1")?.action)
    #expect(calls.told == ["A1"])

    source.choose(row("B2")?.action)
    #expect(calls.told == ["A1", "B2"])
    #expect(settings.placeSource == newPhone)

    source.choose(row("none")?.action)
    #expect(calls.told == ["A1", "B2", nil])
    #expect(settings.placeSource == nil)
    #expect(row("none")?.action == nil)
  }

  @Test func theTrailsPlaceRowsHaveALocationSymbol() {
    let entry = AuditEntry(seq: 1, at: "", kind: AuditKind.place, fields: [:])
    #expect(AuditRowPresentation.symbol(of: AuditTrailRow(entry: entry)) == "location")
  }
}
