import Foundation
import MacsSharedCore

/// A device that has offered its place to the Mac's agents (fx-agents-arch's
/// `2026-11-27-agent-location-design.md`): its `identifierForVendor`, and its model
/// (`iPhone 17 Pro`), never the name the human gave it. A new iPhone, or the app reinstalled,
/// has a new id, and so is a new device.
package struct PlaceDevice: Equatable, Hashable, Codable, Sendable {
  package var id: String
  package var name: String

  package init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}

/// Where the Mac's agents' place comes from, and what they are given (macs's part of the
/// agent-location design): the device chosen as the source, the devices he said Not This
/// Device to, the ones that have offered this run, and the place the harness last reported
/// (`place-changed`). Pure: `LocationSource` keeps it, saves `source` and `declined`
/// (`MacroSpaceSettings`), asks the question and tells the harnesses.
package struct PlaceSourceState: Equatable, Sendable {
  /// The device whose place is the agents'; nil until he says Use It.
  package var source: PlaceDevice?
  /// The devices he answered Not This Device for: never asked about again, but still
  /// choosable from Change.
  package var declined: [PlaceDevice]
  /// The devices that have offered their place since launch (newest name kept).
  package var offered: [PlaceDevice] = []
  /// The place the agents are given now, from the harness's `place-changed`.
  package var place: Place?
  /// Why there is none, when the harness withdrew it (`stale`, `off`).
  package var gone: PlaceGone?
  /// The last place the harness reported, kept when it goes (the Location screen design), so
  /// the pane can show a stale place greyed with its age. Cleared when the source changes or
  /// stops; held in memory only, never saved.
  package var last: Place?

  package init(source: PlaceDevice? = nil, declined: [PlaceDevice] = []) {
    self.source = source
    self.declined = declined
  }

  /// A device offered its place (`place-offered`): remembered among the offers, and whether
  /// to ask him "Use … as the source of where you are?". Asked once per device: never for the
  /// source, nor for a device he declined. A source's new model name is kept.
  package mutating func offer(_ device: PlaceDevice) -> Bool {
    remember(device, in: &offered)
    if source?.id == device.id {
      source = device
      return false
    }
    return !declined.contains { $0.id == device.id }
  }

  /// Use It (or a pick from Change): the device becomes the source, replacing the old one,
  /// and is no longer declined. Returns whether the source changed.
  @discardableResult
  package mutating func use(_ device: PlaceDevice) -> Bool {
    declined.removeAll { $0.id == device.id }
    remember(device, in: &offered)
    let changed = source?.id != device.id
    source = device
    if changed {
      place = nil
      gone = nil
      last = nil
    }
    return changed
  }

  /// Not This Device: never asked about again; the source stays as it was.
  package mutating func decline(_ device: PlaceDevice) {
    guard source?.id != device.id else { return }
    remember(device, in: &declined)
  }

  /// None chosen: no source, so the harness withdraws the place (`off`). The device counts as
  /// declined, so its next offer doesn't ask again (the Locator's pane still lists it). Returns
  /// whether there was one.
  @discardableResult
  package mutating func stopUsing() -> Bool {
    guard let old = source else { return false }
    source = nil
    remember(old, in: &declined)
    place = nil
    gone = .off
    last = nil
    return true
  }

  /// The harness's `place-changed`: the agents' new place, or none and why.
  package mutating func changed(place: Place?, why: PlaceGone?) {
    self.place = place
    gone = place == nil ? (why ?? .off) : nil
    if let place { last = place }
  }

  /// The devices the Locator's pane lists below the source: every one that has offered or been
  /// declined, but the source.
  package var others: [PlaceDevice] {
    var seen = Set<String>()
    return (offered + declined).filter { $0.id != source?.id && seen.insert($0.id).inserted }
  }

  /// The Locator's pane's "Agents see:" line, as FXIsoscope's says it: the place they are
  /// given ("Singapore, Central Region · ±12 m · 22:41+08:00"), or why there is none.
  package var agentsSee: String {
    if let place { return Self.summary(place) }
    guard let source else { return "Nothing: no iPhone is the source" }
    switch gone {
    case .stale?: return "Nothing: \(source.name) hasn't reported lately"
    case .off?, .other?: return "Nothing: \(source.name) isn't sharing"
    case nil: return "Nothing yet: \(source.name) hasn't reported"
    }
  }

  /// A place in a few words: the town and region (else the country, else the coordinates),
  /// the radius, and the time of the fix.
  package static func summary(_ place: Place) -> String {
    let names = [place.locality, place.region].compactMap { $0 }.filter { !$0.isEmpty }
    let named =
      !names.isEmpty
      ? names.map(Place.clean).joined(separator: ", ")
      : place.country.flatMap { $0.isEmpty ? nil : Place.clean($0) }
        ?? String(format: "%.5f, %.5f", place.lat, place.lon)
    return "\(named) · ±\(place.accuracyM) m · \(Place.clock(place.at))"
  }

  private func remember(_ device: PlaceDevice, in list: inout [PlaceDevice]) {
    if let at = list.firstIndex(where: { $0.id == device.id }) {
      list[at] = device
    } else {
      list.append(device)
    }
  }
}
