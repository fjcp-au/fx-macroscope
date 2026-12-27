import Foundation
import MacsModel
import MacsSharedCore

/// What the Locator's pane shows (fx-agents-arch's `2026-11-30-macroscope-location-screen-design.md`),
/// worked out from the source's state and the time, so the inside tests check it without a
/// window; the view draws only what this says.
struct LocationPanePresentation: Equatable {
  /// The reported place, not this app's own `Place` (a spot in the sidebar).
  typealias Place = MacsSharedCore.Place

  /// The header's info: the source's name and its note ("iPhone 17 Pro · Sharing"), or
  /// "No source".
  var header: String
  /// The "Agents are told" section.
  var told: Told
  /// The Source section's radio list: the source, the others by name, then None.
  var rows: [SourceRow]

  /// What the agents are told: a place, a stale place greyed, or nothing and why.
  enum Told: Equatable {
    /// A place: its look, and the `[place: …]` line the agents get.
    case place(PlaceLook, line: String)
    /// The source hasn't reported lately: why, the last place (greyed, its age ticking),
    /// and the gone line the agents get in its place.
    case stale(reason: String, last: PlaceLook, line: String)
    /// Nothing: why, and the gone line the agents get when the place was withdrawn.
    case nothing(reason: String, line: String?)
  }

  /// A place as the pane words it.
  struct PlaceLook: Equatable {
    /// Locality, region and country, whichever exist; the time zone when none do.
    var words: String
    /// The radius and the time zone ("±12 m · Australia/Hobart").
    var facts: String
    /// How long ago it was reported ("2 minutes ago"), or the clock time when `at` doesn't parse.
    var age: String
    /// The age's tooltip: "Reported at 14:05+11:00 by iPhone 17 Pro".
    var reported: String

    /// The facts line as drawn: the facts, then the age.
    var factsLine: String { "\(facts) · \(age)" }
  }

  /// One row of the Source radio list.
  struct SourceRow: Equatable, Identifiable {
    /// What a click on the row does.
    enum Action: Equatable {
      case use(PlaceDevice)
      case stopUsing
    }

    /// The accessibility id: `location-source:<device id>`, `location-source:none`, or
    /// `location-source:no-device` for the greyed row.
    var id: String
    var name: String
    var note: String?
    var isChosen: Bool
    /// The greyed "No iPhone has offered its place yet" row: no mark, no click.
    var isGreyed = false
    /// None for the chosen row and the greyed one: a click does nothing.
    var action: Action?
    var help: String?
  }

  static let noSource = "No source"
  static let noneName = "None"
  static let noneNote = "Agents aren't told where you are"
  static let noneHelp = "Stop telling agents where you are"
  static let noDevice = "No iPhone has offered its place yet"
  static let offeredNote = "Offered its place"
  static let notUsedNote = "Not used"
  static let idPrefix = "location-source:"

  static func make(
    state: PlaceSourceState, now: Date, locale: Locale = .autoupdatingCurrent
  ) -> LocationPanePresentation {
    LocationPanePresentation(
      header: header(state), told: told(state, now: now, locale: locale), rows: rows(state))
  }

  /// The radio list: the source, then the others by name, then None; with no device known, a
  /// greyed row, then None, chosen. Two rows of one name end their notes with the last four
  /// characters of their ids.
  static func rows(_ state: PlaceSourceState) -> [SourceRow] {
    let others = state.others.sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
    let devices = (state.source.map { [$0] } ?? []) + others
    let names = Dictionary(grouping: devices, by: \.name)
    var rows = devices.map { device -> SourceRow in
      let isChosen = device.id == state.source?.id
      var note = isChosen ? sourceNote(state) : deviceNote(device, state: state)
      if names[device.name, default: []].count > 1 { note += " · \(device.id.suffix(4))" }
      return SourceRow(
        id: idPrefix + device.id, name: device.name, note: note, isChosen: isChosen,
        action: isChosen ? nil : .use(device),
        help: isChosen ? nil : "Use \(device.name) as the source of where you are")
    }
    if devices.isEmpty {
      rows.append(
        SourceRow(id: idPrefix + "no-device", name: noDevice, isChosen: false, isGreyed: true))
    }
    let noneChosen = state.source == nil
    rows.append(
      SourceRow(
        id: idPrefix + "none", name: noneName, note: noneNote, isChosen: noneChosen,
        action: noneChosen ? nil : .stopUsing, help: noneChosen ? nil : noneHelp))
    return rows
  }

  /// A device that isn't the source: "Offered its place" when it offered and isn't declined;
  /// else "Not used" (a source the human stopped lands in `declined`, so no note says he declined it).
  private static func deviceNote(_ device: PlaceDevice, state: PlaceSourceState) -> String {
    let offered = state.offered.contains { $0.id == device.id }
    let declined = state.declined.contains { $0.id == device.id }
    return offered && !declined ? offeredNote : notUsedNote
  }

  /// The source's note, from its place and why it went: "Sharing", "Hasn't reported lately",
  /// "Not sharing" or "Hasn't reported yet".
  static func sourceNote(_ state: PlaceSourceState) -> String {
    if state.place != nil { return "Sharing" }
    switch state.gone {
    case .stale?: return "Hasn't reported lately"
    case .off?, .other?: return "Not sharing"
    case nil: return "Hasn't reported yet"
    }
  }

  static func header(_ state: PlaceSourceState) -> String {
    guard let source = state.source else { return noSource }
    return "\(source.name) · \(sourceNote(state))"
  }

  static func told(_ state: PlaceSourceState, now: Date, locale: Locale) -> Told {
    if let place = state.place, let line = place.line(level: .precise) {
      return .place(look(place, state: state, now: now, locale: locale), line: line)
    }
    if state.gone == .stale, let last = state.last {
      return .stale(
        reason: state.agentsSee, last: look(last, state: state, now: now, locale: locale),
        line: Place.goneLine(.stale, last: last))
    }
    return .nothing(reason: state.agentsSee, line: state.gone.map { Place.goneLine($0) })
  }

  static func look(_ place: Place, state: PlaceSourceState, now: Date, locale: Locale) -> PlaceLook {
    let named = [place.locality, place.region, place.country].compactMap { $0 }
      .filter { !$0.isEmpty }.map(Place.clean)
    let clock = Place.clock(place.at)
    let age = reportedAt(place.at).map {
      SessionRowPresentation.relativeTime($0, now: now, style: .full, locale: locale)
    }
    let by = place.sourceName.flatMap { $0.isEmpty ? nil : Place.clean($0) }
      ?? state.source.map { Place.clean($0.name) } ?? place.sourceLabel
    return PlaceLook(
      words: named.isEmpty ? Place.clean(place.timeZone) : named.joined(separator: ", "),
      facts: "±\(place.accuracyM) m · \(Place.clean(place.timeZone))",
      age: age ?? clock,
      reported: "Reported at \(clock) by \(by)")
  }

  /// `Place.at` as a date: offset-aware ISO 8601, with or without fractional seconds, a space
  /// read as the `T`; nil when it doesn't parse.
  static func reportedAt(_ at: String) -> Date? {
    var text = at
    if text.count > 10, text[text.index(text.startIndex, offsetBy: 10)] == " " {
      text.replaceSubrange(
        text.index(text.startIndex, offsetBy: 10)...text.index(text.startIndex, offsetBy: 10),
        with: "T")
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text)
  }
}
