import AppKit
import MacsModel
import MacsSharedCore

/// A Services group's row id (fx-agents-arch's `docs/2026-12-01-services-groups-design.md`,
/// items 042136 and 105750): typed, as `ShellPlace` is, so it can't be taken for a tree key.
///
/// - **Two groups:** the top one, beside the macrospace (the Pacer, the Audit trail,
///   Providers, MCP Servers, Location), and the macrospace's own, under its row (Macromail, Resuming).
/// - **A group is a folder:** it opens and closes like one, and can be selected, as the
///   macrospace row can. Nothing is on disk.
struct ServicesGroupID: Hashable, Sendable {
  enum Scope: Hashable, Sendable {
    /// At the top of every list root, beside the macrospace: the suite's services.
    case top
    /// Under the macrospace's row: the macrospace's own services.
    case macrospace
  }

  let scope: Scope

  /// The group's disclosure key in `SidebarState`, as a folder's path is one.
  var key: String { Self.key(scope) }

  static func key(_ scope: Scope) -> String {
    switch scope {
    case .top: topKey
    case .macrospace: macrospaceKey
    }
  }

  static let topKey = "services:top"
  static let macrospaceKey = "services:macrospace"
  /// Both keys: both groups start open (`sidebarOpenByDefault`).
  static let keys: Set<String> = [topKey, macrospaceKey]

  /// The row's name (item 230658, the human): the top group, the same in every window, is
  /// Omniservices; the macrospace's own, under its row, is Macroservices.
  static func title(_ scope: Scope) -> String {
    switch scope {
    case .top: "Omniservices"
    case .macrospace: "Macroservices"
    }
  }

  /// The row's symbols (outline and filled).
  static let symbol = "square.stack.3d.up"
  static let filledSymbol = "square.stack.3d.up.fill"
}

extension AppModel {
  /// A group's row at `depth`, its chevron open or closed as the human left it.
  func servicesGroupItem(
    _ scope: ServicesGroupID.Scope, depth: Int, build: SidebarBuild?
  ) -> SidebarItem {
    let key = ServicesGroupID.key(scope)
    return SidebarItem(
      kind: .services(scope), depth: depth, id: ServicesGroupID(scope: scope),
      isExpanded: build?.isExpanded(key) ?? isExpanded(key))
  }

  /// The selected group's row id; nil while no group is selected.
  var selectedServicesGroupID: ServicesGroupID? {
    macroWindow.selectedServicesGroup.map(ServicesGroupID.init(scope:))
  }

  /// The group's services at `depth`, in Finder's order by name, as every list is (item
  /// 131403): the top one's the Pacer, the Audit trail, Providers, MCP Servers and Location;
  /// the macrospace's Macromail (or the note that an anonymous window's mail isn't moved),
  /// Resuming and each declared process (item 074504).
  func serviceItems(_ scope: ServicesGroupID.Scope, depth: Int) -> [SidebarItem] {
    let items = unsortedServiceItems(scope, depth: depth)
    let named = items.map { (item: $0, order: (name: rowLook(of: $0.kind).name, key: Self.orderKey($0.id))) }
    return named.sorted { NavOrder.compare($0.order, $1.order) }.map(\.item)
  }

  private func unsortedServiceItems(
    _ scope: ServicesGroupID.Scope, depth: Int
  ) -> [SidebarItem] {
    switch scope {
    case .top:
      return [
        SidebarItem(kind: .pacer, depth: depth, id: Self.pacerRowID),
        SidebarItem(kind: .audit, depth: depth, id: Self.auditRowID),
        SidebarItem(kind: .providers, depth: depth, id: Self.providersRowID),
        SidebarItem(kind: .mcpServers, depth: depth, id: Self.mcpServersRowID),
        SidebarItem(kind: .location, depth: depth, id: Self.locationRowID),
      ]
    case .macrospace:
      let mail =
        canGo(.macromail)
        ? SidebarItem(kind: .macromail, depth: depth, id: Self.macromailRowID)
        : SidebarItem(kind: .mailNotMoved, depth: depth, id: Self.mailNotMovedRowID)
      // Default Provider (item 150511): a macrospace's own; the scratch window has none.
      let provider =
        canGo(.defaultProvider)
        ? [SidebarItem(kind: .defaultProvider, depth: depth, id: Self.defaultProviderRowID)] : []
      return [mail, SidebarItem(kind: .resuming, depth: depth, id: Self.resumingRowID)]
        + provider + processItems(depth: depth)
    }
  }

  /// `block` (a services group and the rows under it) after `rows`, the rows of its level and
  /// every row under them: a group lists last at its level, whatever its name (item 230657,
  /// an exception to 131403's order by name). It keys on where the block comes from, its
  /// kind, never on its name.
  static func servicesLast(_ block: [SidebarItem], after rows: [SidebarItem]) -> [SidebarItem] {
    rows + block
  }

  /// A row id as the tie-break of two rows of the same name.
  static func orderKey(_ id: AnyHashable) -> String { String(describing: id.base) }

  /// The group a service's row id is in (`serviceScopes`); nil for any other row.
  static func servicesScope(of id: AnyHashable) -> ServicesGroupID.Scope? {
    serviceScopes[id]?.scope
  }

  /// Opens the rows above a service its `select*` has just selected, so a service reached
  /// from outside the list (a favourite, Go, back or forward, the launch selection) is
  /// listed: a top service's group; a macrospace service's group and the macrospace row
  /// while the list root is the macrospace. Under a folder root a macrospace service isn't
  /// listed, so nothing opens; its pane still shows. Follows `revealTreeRow`. Show Services
  /// turns back on (item 133730): a restored selection never gets here while it is off
  /// (`restoreSelection`).
  func revealServiceRow(_ scope: ServicesGroupID.Scope) {
    setShowsServices(true)
    var keys: Set<String> = [ServicesGroupID.key(scope)]
    if scope == .macrospace {
      guard macroWindow.listRoot == MacroSpaceTree.rootKey else { return }
      keys.insert(MacroSpaceTree.rootKey)
    }
    setExpanded(keys, true)
  }

  /// Whether the focused row is a Services group or one of its services.
  var isServiceSelected: Bool {
    guard let selection = sidebarSelection else { return false }
    return selection.base is ServicesGroupID || Self.servicesScope(of: selection) != nil
  }

  /// Selects the list's root row, as a click on it does: the macrospace row at the
  /// macrospace, else the root folder's or microspace's row. Where a hidden service's
  /// selection goes (item 133730).
  func selectListRootRow() {
    clickTreeRow(shownListRoot)
  }

  /// A group's roll-up: the highest state of its services (`NavRollUp`), as a microspace's
  /// is of its agents. The note that mail isn't moved has no state, so it puts in nothing.
  func servicesNavState(_ scope: ServicesGroupID.Scope, now: Date = Date()) -> NavState {
    NavRollUp.highest(serviceItems(scope, depth: 0).compactMap { navState(of: $0.kind, now: now) })
  }

  /// A group's symbol in its roll-up's look, filled or outline, and its colour: the content
  /// area draws it as the list does.
  func servicesSymbol(_ scope: ServicesGroupID.Scope) -> (name: String, color: NSColor?) {
    let look = servicesNavState(scope).look
    let name = look.filled ? ServicesGroupID.filledSymbol : ServicesGroupID.symbol
    return (name, ListNameCell.color(.tone(look.tone)))
  }

  /// The line under a selected group's name in the content area: its services' names, as
  /// "Pacer, Auditor, Providers, MCP Servers and Locator".
  func servicesLine(_ scope: ServicesGroupID.Scope) -> String {
    Self.namesLine(serviceItems(scope, depth: 0).map { rowLook(of: $0.kind).name })
  }

  /// `names` as a sentence lists them: commas, then "and" before the last.
  static func namesLine(_ names: [String]) -> String {
    guard let last = names.last, names.count > 1 else { return names.first ?? "" }
    return names.dropLast().joined(separator: ", ") + " and " + last
  }
}
