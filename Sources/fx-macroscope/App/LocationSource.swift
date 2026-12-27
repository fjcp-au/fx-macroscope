import AppKit
import MacsModel
import MacsSharedCore
import Observation

/// The Mac's side of the agent-location design (fx-agents-arch's
/// `2026-11-27-agent-location-design.md`): the iPhone whose place the agents are given. The
/// Mac has no place of its own and no CoreLocation; it only chooses the source.
///
/// - **The question:** the first time a device offers its place (`place-offered`), it asks once
///   "Use iPhone 17 Pro as the source of where you are?" (Use It, Not This Device); until he
///   answers, no place reaches an agent. A declined device is never asked about again.
/// - **The source** is kept in the Mac's settings (`MacroSpaceSettings.placeSource`), given to
///   each window's harness in `share`, and to every running one with `place-source` when it
///   changes (none withdraws the place as `off`).
/// - **The Location item** in the navigation column (`LocationPaneView`, tour finding 14:
///   it was the app menu's Location submenu) shows it: what the agents are told, from the
///   harness's `place-changed`, and a radio list of the devices and None, where a click
///   chooses (`choose`).
@MainActor
@Observable
final class LocationSource {
  static let shared = LocationSource()

  private(set) var state: PlaceSourceState

  /// The device asked about now, and the ones waiting their turn.
  private(set) var asking: PlaceDevice?
  private(set) var waiting: [PlaceDevice] = []

  @ObservationIgnored private let settings: MacroSpaceSettings
  /// Asks the question; answers true for Use It. An alert in the app, a fake in tests.
  @ObservationIgnored var ask: @MainActor (PlaceDevice) async -> Bool
  /// Tells every running harness the source's id (nil: none). Set at launch to reach every
  /// window's (`WindowHarness.setPlaceSource`).
  @ObservationIgnored var tell: @MainActor (String?) -> Void = { _ in }

  init(settings: MacroSpaceSettings = MacroSpaceSettings()) {
    self.settings = settings
    ask = { await LocationSource.alert($0) }
    state = PlaceSourceState(source: settings.placeSource, declined: settings.placeDeclined)
  }

  /// A harness says a device offers its place: ask about it, once, unless it is the
  /// source or was declined. Every window's harness may pass the same offer on.
  func offered(_ device: PlaceDevice) {
    let ask = state.offer(device)
    save()
    guard ask, asking?.id != device.id, !waiting.contains(where: { $0.id == device.id }) else {
      return
    }
    waiting.append(device)
    if asking == nil { askNext() }
  }

  /// A harness says what the agents are given now.
  func changed(place: MacsSharedCore.Place?, why: PlaceGone?) {
    state.changed(place: place, why: why)
  }

  /// A click on a Source row in the Locator's pane: its action, if it has one (the chosen
  /// row's is none).
  func choose(_ action: LocationPanePresentation.SourceRow.Action?) {
    switch action {
    case .use(let device)?: use(device)
    case .stopUsing?: stopUsing()
    case nil: break
    }
  }

  /// Use It, or a click on a device's row: the device is the source, replacing any other.
  func use(_ device: PlaceDevice) {
    waiting.removeAll { $0.id == device.id }
    if state.use(device) { tell(device.id) }
    save()
  }

  /// A click on None: no source; every harness withdraws the place.
  func stopUsing() {
    if state.stopUsing() { tell(nil) }
    save()
  }

  private func askNext() {
    guard asking == nil, !waiting.isEmpty else { return }
    let device = waiting.removeFirst()
    // Answered before its turn (a click on its row, or None made it declined).
    guard state.source?.id != device.id, !state.declined.contains(where: { $0.id == device.id })
    else { return askNext() }
    asking = device
    Task { @MainActor in
      let useIt = await ask(device)
      asking = nil
      if useIt {
        use(device)
      } else {
        state.decline(device)
        save()
      }
      askNext()
    }
  }

  private func save() {
    settings.placeSource = state.source
    settings.placeDeclined = state.declined
  }

  /// The question, as an alert.
  static func alert(_ device: PlaceDevice) async -> Bool {
    let alert = NSAlert()
    alert.messageText = "Use \(device.name) as the source of where you are?"
    alert.informativeText =
      "Your agents are told where you are, from this device, while FXIsoscope shares its "
      + "location. You can change or stop it in Location, in the navigation column."
    alert.addButton(withTitle: "Use It")
    alert.addButton(withTitle: "Not This Device")
    NSApp.activate()
    return alert.runModal() == .alertFirstButtonReturn
  }
}
