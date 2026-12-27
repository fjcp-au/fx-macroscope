import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The Location pane's presentation (the Location screen design, loc-a): the header's info,
/// and what the agents are told — a place, a stale place greyed, or nothing and why.
struct LocationPanePresentationTests {
  private typealias Place = MacsSharedCore.Place

  private let phone = PlaceDevice(id: "A1", name: "iPhone 17 Pro")
  private let english = Locale(identifier: "en_US")
  /// Two minutes after `hobart()` was reported.
  private let now = Date(timeIntervalSince1970: 1_796_871_900 + 120)

  /// Reported at 2026-12-10T14:05:00+11:00 (1_796_871_900 s).
  private static func hobart(at: String = "2026-12-10T14:05:00+11:00") -> Place {
    Place(
      lat: -42.88214, lon: 147.32719, accuracyM: 12, locality: "Hobart", region: "Tasmania",
      country: "Australia", timeZone: "Australia/Hobart", at: at, sourceName: "iPhone 17 Pro")
  }

  private func make(_ state: PlaceSourceState) -> LocationPanePresentation {
    LocationPanePresentation.make(state: state, now: now, locale: english)
  }

  private var hobartLook: LocationPanePresentation.PlaceLook {
    LocationPanePresentation.PlaceLook(
      words: "Hobart, Tasmania, Australia", facts: "±12 m · Australia/Hobart",
      age: "2 minutes ago", reported: "Reported at 14:05+11:00 by iPhone 17 Pro")
  }

  @Test func aPlaceGivesItsWordsFactsAgeAndLine() {
    var state = PlaceSourceState(source: phone)
    state.changed(place: Self.hobart(), why: nil)
    #expect(
      make(state).told
        == .place(
          hobartLook,
          line: "[place: -42.88214, 147.32719 (±12 m); Hobart, Tasmania, Australia; time zone "
            + "Australia/Hobart; from the iPhone at 14:05+11:00]"))
    #expect(hobartLook.factsLine == "±12 m · Australia/Hobart · 2 minutes ago")
  }

  @Test func aPlaceWithNoNamesIsWordedByItsTimeZone() {
    var place = Self.hobart()
    place.locality = nil
    place.region = ""
    place.country = nil
    var state = PlaceSourceState(source: phone)
    state.changed(place: place, why: nil)
    guard case .place(let look, _) = make(state).told else {
      Issue.record("expected a place")
      return
    }
    #expect(look.words == "Australia/Hobart")
  }

  @Test func staleWithALastPlaceGivesTheGreyedPlaceAndItsGoneLine() {
    var state = PlaceSourceState(source: phone)
    state.changed(place: Self.hobart(), why: nil)
    state.changed(place: nil, why: .stale)
    #expect(
      make(state).told
        == .stale(
          reason: "Nothing: iPhone 17 Pro hasn't reported lately", last: hobartLook,
          line: "[place: no longer known; the iPhone last reported at 14:05+11:00]"))
  }

  @Test func staleWithNoLastPlaceGivesTheReasonAndNoLongerKnown() {
    var state = PlaceSourceState(source: phone)
    state.changed(place: nil, why: .stale)
    #expect(
      make(state).told
        == .nothing(
          reason: "Nothing: iPhone 17 Pro hasn't reported lately", line: "[place: no longer known]"))
  }

  @Test func eachOtherReasonGivesItsReasonAndGoneLine() {
    var state = PlaceSourceState(source: phone)
    #expect(
      make(state).told == .nothing(reason: "Nothing yet: iPhone 17 Pro hasn't reported", line: nil))
    state.changed(place: Self.hobart(), why: nil)
    state.changed(place: nil, why: .off)
    #expect(
      make(state).told
        == .nothing(reason: "Nothing: iPhone 17 Pro isn't sharing", line: "[place: no longer shared]"))
    state.stopUsing()
    #expect(
      make(state).told
        == .nothing(reason: "Nothing: no iPhone is the source", line: "[place: no longer shared]"))
    #expect(
      make(PlaceSourceState()).told
        == .nothing(reason: "Nothing: no iPhone is the source", line: nil))
  }

  @Test func anUnparsableTimeShowsTheClock() {
    var state = PlaceSourceState(source: phone)
    state.changed(place: Self.hobart(at: "14:05 yesterday"), why: nil)
    guard case .place(let look, _) = make(state).told else {
      Issue.record("expected a place")
      return
    }
    #expect(look.age == "14:05 yesterday")
  }

  @Test func aSpaceForTheTIsReadAndTheAgeCounts() {
    #expect(
      LocationPanePresentation.reportedAt("2026-12-10 14:05:00+11:00")
        == Date(timeIntervalSince1970: 1_796_871_900))
    #expect(
      LocationPanePresentation.reportedAt("2026-12-10T14:05:00.250+11:00")
        == Date(timeIntervalSince1970: 1_796_871_900.25), "fractional seconds read too")
    var state = PlaceSourceState(source: phone)
    state.changed(place: Self.hobart(at: "2026-12-10 13:05:00+11:00"), why: nil)
    guard case .place(let look, _) = make(state).told else {
      Issue.record("expected a place")
      return
    }
    #expect(look.age == "1 hour ago")
  }

  @Test func theHeaderNamesTheSourceAndItsNoteOrNoSource() {
    #expect(make(PlaceSourceState()).header == "No source")
    var state = PlaceSourceState(source: phone)
    #expect(make(state).header == "iPhone 17 Pro · Hasn't reported yet")
    state.changed(place: Self.hobart(), why: nil)
    #expect(make(state).header == "iPhone 17 Pro · Sharing")
    state.changed(place: nil, why: .stale)
    #expect(make(state).header == "iPhone 17 Pro · Hasn't reported lately")
    state.changed(place: nil, why: .off)
    #expect(make(state).header == "iPhone 17 Pro · Not sharing")
    state.stopUsing()
    #expect(make(state).header == "No source")
  }

  // MARK: - The Source radio list (loc-c)

  private typealias Row = LocationPanePresentation.SourceRow

  private func rows(_ state: PlaceSourceState) -> [Row] { LocationPanePresentation.rows(state) }

  private static let none = Row(
    id: "location-source:none", name: "None", note: "Agents aren't told where you are",
    isChosen: false, action: .stopUsing, help: "Stop telling agents where you are")

  @Test func theRowsAreTheSourceTheOthersByNameThenNone() {
    let zed = PlaceDevice(id: "Z9", name: "iPhone 18")
    let air = PlaceDevice(id: "C3", name: "iPhone Air")
    let old = PlaceDevice(id: "D4", name: "iPhone 16")
    var state = PlaceSourceState(source: phone, declined: [old])
    _ = state.offer(zed)
    _ = state.offer(air)
    state.changed(place: Self.hobart(), why: nil)
    #expect(
      rows(state) == [
        Row(id: "location-source:A1", name: "iPhone 17 Pro", note: "Sharing", isChosen: true),
        Row(
          id: "location-source:D4", name: "iPhone 16", note: "Not used", isChosen: false,
          action: .use(old), help: "Use iPhone 16 as the source of where you are"),
        Row(
          id: "location-source:Z9", name: "iPhone 18", note: "Offered its place", isChosen: false,
          action: .use(zed), help: "Use iPhone 18 as the source of where you are"),
        Row(
          id: "location-source:C3", name: "iPhone Air", note: "Offered its place", isChosen: false,
          action: .use(air), help: "Use iPhone Air as the source of where you are"),
        Self.none,
      ])
  }

  @Test func aStoppedSourceReadsNotUsedAndNoneIsChosen() {
    var state = PlaceSourceState(source: phone)
    _ = state.offer(phone)
    state.stopUsing()
    #expect(
      rows(state) == [
        Row(
          id: "location-source:A1", name: "iPhone 17 Pro", note: "Not used", isChosen: false,
          action: .use(phone), help: "Use iPhone 17 Pro as the source of where you are"),
        Row(
          id: "location-source:none", name: "None", note: "Agents aren't told where you are",
          isChosen: true),
      ])
  }

  @Test func twoRowsOfOneNameEndWithTheirIdsLastFour() {
    let twin = PlaceDevice(id: "0000-A3F2", name: "iPhone 17 Pro")
    var state = PlaceSourceState(source: PlaceDevice(id: "1111-B7C1", name: "iPhone 17 Pro"))
    _ = state.offer(twin)
    #expect(rows(state).map(\.note) == [
      "Hasn't reported yet · B7C1", "Offered its place · A3F2", "Agents aren't told where you are",
    ])
  }

  @Test func withNoDeviceAGreyedRowThenNoneChosen() {
    #expect(
      rows(PlaceSourceState()) == [
        Row(
          id: "location-source:no-device", name: "No iPhone has offered its place yet",
          isChosen: false, isGreyed: true),
        Row(
          id: "location-source:none", name: "None", note: "Agents aren't told where you are",
          isChosen: true),
      ])
  }
}
