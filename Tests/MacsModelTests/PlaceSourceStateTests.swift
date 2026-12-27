import Foundation
import MacsSharedCore
import Testing

@testable import MacsModel

/// The Mac's choice of the place source (the agent-location design): asked once per device,
/// a declined device never asked again, Stop Using withdrawing, "Agents see:" as it reads,
/// and the choice kept in the Mac's settings.
struct PlaceSourceStateTests {
  private let phone = PlaceDevice(id: "A1", name: "iPhone 17 Pro")
  private let newPhone = PlaceDevice(id: "B2", name: "iPhone 18")

  private static func singapore(locality: String? = "Singapore", region: String? = "Central Region")
    -> Place
  {
    Place(
      lat: 1.29027, lon: 103.85196, accuracyM: 12, locality: locality, region: region,
      country: "Singapore", timeZone: "Asia/Singapore", at: "2026-11-27T22:41:07+08:00")
  }

  @Test func aNewDeviceIsAskedAboutOnce() {
    var state = PlaceSourceState()
    let first = state.offer(phone)
    #expect(first)
    state.use(phone)
    let again = state.offer(phone)
    #expect(!again)
    #expect(state.source == phone)
  }

  @Test func aDeclinedDeviceIsNotAskedAgainAndTheSourceStays() {
    var state = PlaceSourceState(source: phone)
    let first = state.offer(newPhone)
    #expect(first)
    state.decline(newPhone)
    let again = state.offer(newPhone)
    #expect(!again)
    #expect(state.source == phone)
    #expect(state.others == [newPhone])
  }

  @Test func useItReplacesTheOldSourceAndUndeclines() {
    var state = PlaceSourceState(source: phone, declined: [newPhone])
    state.changed(place: Self.singapore(), why: nil)
    let changed = state.use(newPhone)
    #expect(changed)
    #expect(state.source == newPhone)
    #expect(state.declined.isEmpty)
    #expect(state.place == nil)
    let same = state.use(newPhone)
    #expect(!same, "the source already")
  }

  @Test func stopUsingWithdrawsAndDoesNotAskAgain() {
    var state = PlaceSourceState(source: phone)
    let stopped = state.stopUsing()
    #expect(stopped)
    #expect(state.source == nil)
    #expect(state.gone == .off)
    let asked = state.offer(phone)
    #expect(!asked)
    #expect(state.others == [phone])
    let stoppedAgain = state.stopUsing()
    #expect(!stoppedAgain)
  }

  @Test func theSourcesNewNameIsKept() {
    var state = PlaceSourceState(source: phone)
    _ = state.offer(PlaceDevice(id: "A1", name: "iPhone 17 Pro Max"))
    #expect(state.source?.name == "iPhone 17 Pro Max")
  }

  @Test func agentsSeeReadsAsTheDesignSays() {
    var state = PlaceSourceState()
    #expect(state.agentsSee == "Nothing: no iPhone is the source")
    state.use(phone)
    #expect(state.agentsSee == "Nothing yet: iPhone 17 Pro hasn't reported")
    state.changed(place: Self.singapore(), why: nil)
    #expect(state.agentsSee == "Singapore, Central Region · ±12 m · 22:41+08:00")
    state.changed(place: nil, why: .stale)
    #expect(state.agentsSee == "Nothing: iPhone 17 Pro hasn't reported lately")
    state.changed(place: nil, why: .off)
    #expect(state.agentsSee == "Nothing: iPhone 17 Pro isn't sharing")
  }

  @Test func lastFollowsEachPlaceStaysWhenItGoesAndClearsOnUseAndStop() {
    var state = PlaceSourceState(source: phone)
    #expect(state.last == nil)
    state.changed(place: Self.singapore(), why: nil)
    #expect(state.last == Self.singapore())
    let moved = Self.singapore(locality: "Jurong")
    state.changed(place: moved, why: nil)
    #expect(state.last == moved)
    state.changed(place: nil, why: .stale)
    #expect(state.last == moved, "kept when the place goes")
    state.use(phone)
    #expect(state.last == moved, "the same source keeps it")
    state.use(newPhone)
    #expect(state.last == nil, "another source clears it")
    state.changed(place: Self.singapore(), why: nil)
    state.stopUsing()
    #expect(state.last == nil, "stopping clears it")
  }

  @Test func aPlaceWithoutATownIsNamedByCountryElseCoordinates() {
    #expect(
      PlaceSourceState.summary(Self.singapore(locality: nil, region: nil))
        == "Singapore · ±12 m · 22:41+08:00")
    var bare = Self.singapore(locality: nil, region: nil)
    bare.country = nil
    #expect(PlaceSourceState.summary(bare) == "1.29027, 103.85196 · ±12 m · 22:41+08:00")
  }

  @Test func theSourceAndDeclinedAreKeptInSettings() throws {
    let defaults = try #require(UserDefaults(suiteName: "place-source-\(UUID())"))
    let settings = MacroSpaceSettings(defaults: defaults)
    #expect(settings.placeSource == nil)
    #expect(settings.placeDeclined.isEmpty)
    settings.placeSource = phone
    settings.placeDeclined = [newPhone]
    let again = MacroSpaceSettings(defaults: defaults)
    #expect(again.placeSource == phone)
    #expect(again.placeDeclined == [newPhone])
    again.placeSource = nil
    #expect(MacroSpaceSettings(defaults: defaults).placeSource == nil)
  }
}
