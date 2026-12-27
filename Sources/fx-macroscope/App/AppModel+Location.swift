import Foundation
import MacsModel

/// The Location item (tour finding 14, the human, 30 Nov): the app menu's Location submenu moved
/// into the navigation column, as a shared row above the macrospace's, after Providers. Its pane
/// (`LocationPaneView`) says what the agents are told, and lists the devices and None to
/// choose the source from; the source itself is `LocationSource.shared`, the app's one.
///
/// - **Always there** (finding 50): its icon is its state (Location's own table, the
///   navigation states design, `LocationRow.navState`): a grey outline with no source, never
///   faded; its pane has None chosen then.
/// - **A place** (`GoPlace.location`, `Place.location`): back and forward, Add to Favourites,
///   the selection.
extension AppModel {
  /// The Locator row's id in the selection: no session has it.
  static let locationRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A120")!

  /// How the Locator row looks: its state's look; its tooltip is what the agents see.
  var locationRowLook: ListRowLook {
    Self.locationRowLook(LocationSource.shared.state, asking: LocationSource.shared.asking != nil)
  }

  /// The Locator row's look for a given source state, and whether a device asks to share.
  static func locationRowLook(_ state: PlaceSourceState, asking: Bool = false) -> ListRowLook {
    ListRowLook(
      name: LocationRow.title, outline: .symbol(LocationRow.symbol),
      filled: .symbol(LocationRow.filledSymbol), state: LocationRow.navState(state, asking: asking),
      help: LocationRow.help(state))
  }
}

/// The Locator row's words and symbol, shared by the navigation column and the pane.
enum LocationRow {
  static let title = "Locator"
  static let symbol = "location.circle"
  static let filledSymbol = "location.circle.fill"

  /// The row's tooltip: what the agents see, and the source.
  static func help(_ state: PlaceSourceState) -> String {
    "Agents see: \(state.agentsSee)\nSource: \(sourceName(state))"
  }

  /// The source's name, or None.
  static func sourceName(_ state: PlaceSourceState) -> String { state.source?.name ?? "None" }

}
