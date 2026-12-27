import Foundation
import MacsModel
import MacsSharedCore

/// The Default Provider item (fx-agents-arch's `docs/designs/2026-12-11-150511-default-provider-
/// per-macrospace-design.md`): this window's macrospace's own default provider, a row in its
/// Macroservices group. Its pane (`DefaultProviderPaneView`) lists "Global default (NAME)" and
/// each provider; a click sets or clears the macrospace's level.
///
/// - **Not in the scratch window** or one with no macrospace root (`providerRoot`): `canGo`
///   says no, and no row is listed.
/// - **Its state** says whether the macrospace sets its own default.
/// - **A place** (`GoPlace.defaultProvider`, `Place.defaultProvider`): back and forward, Add to
///   Favourites, the saved selection.
extension AppModel {
  /// The Default Provider row's id in the selection, fixed as the Locator's is.
  static let defaultProviderRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A122")!

  /// The row's navigation state: Resting while the macrospace sets its own default, Off while
  /// it follows the global one.
  var defaultProviderNavState: NavState {
    DefaultProviderRow.navState(macrospaceDefaultProvider)
  }

  /// Reads the macrospace's default from the files into `macrospaceDefaultProvider`: after
  /// a set, when the pane appears and when the window comes to the front.
  func refreshMacrospaceDefaultProvider() {
    let name = providerChoices().macrospaceName
    if macrospaceDefaultProvider != name { macrospaceDefaultProvider = name }
  }

  /// Shows the Default Provider pane, leaving the selected session selected underneath, as the
  /// Providers pane does. Its row is in the macrospace's Services group: a closed group opens.
  func selectDefaultProvider() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.defaultProvider)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.macrospace)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }
}

/// The Default Provider row's words and states, shared by the list, column 0 and the pane.
enum DefaultProviderRow {
  static let title = "Default Provider"
  static let help = "The provider this macrospace's new agents start on"
  /// Where the row is, as a caption elsewhere names it.
  static let path = "Macroservices › Default Provider"

  /// Resting, naming the provider, while the macrospace sets one; Off while it follows the
  /// global default.
  static func navState(_ macrospaceName: String?) -> NavState {
    guard let macrospaceName else { return NavState("Follows global", .off) }
    return NavState(ProviderDisplayName.titled(macrospaceName), .resting)
  }

  /// Under the list: the file that sets the macrospace's default; nil while none does.
  static func fileCaption(_ choices: ProviderChoices) -> String? {
    guard choices.macrospaceName != nil, let file = choices.macrospaceFile else { return nil }
    return "Set in .macrospace/\(file)"
  }
}
