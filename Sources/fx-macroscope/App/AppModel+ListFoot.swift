import Foundation
import MacsModel
import MacsSharedCore
import MicroProtocol

/// The foot of column 1 (fl-macs-4, fx-agents-arch's Finder look design, "The path bar" and
/// "The status strip"): the path bar's names and the status strip's bars and words, as plain
/// values, so they are tested without drawing them (`ListFootView` draws them).
extension AppModel {
  /// The path bar's names, as Finder's (backlog 20261129235545): from the macrospace down
  /// to the selected row, or to the root shown while the selection isn't one of the list's
  /// rows. Each name has its row's look (`listRowLook`), so its icon is the row's.
  ///
  /// - **Above the list's rows:** a folder or microspace the tree doesn't know (an
  ///   anonymous macrospace's absolute path above its folders) is left out. Each name above
  ///   the root carries the agents under it, but outside the root, that need the human.
  /// - **The list's rows:** the selected row and every row it is under.
  /// - **A service or a Services group** is named from its id, not the listed rows, so the
  ///   path holds with its group closed or under a folder root (the services groups design):
  ///   `Services › Pacer` for a top one, `fx-agents › Services › Macromail` for the
  ///   macrospace's (`servicePath`).
  /// - Empty without a macrospace.
  var listPath: [ListPathItem] {
    let build = SidebarBuild(model: self)
    return listPath(build: build, items: listItems(build: build))
  }

  /// The keys from the macrospace's down to the root shown (a fallback root's, when the
  /// saved one is gone): the path bar's and the window title's.
  func rootPathKeys(build: SidebarBuild) -> [String] {
    var keys = [listRootNode(build: build).path]
    while let first = keys.first, first != MacroSpaceTree.rootKey {
      keys.insert(Self.parentKey(of: first), at: 0)
    }
    return keys
  }

  /// The path bar's names from a build and rows already made (the list's own, in its
  /// refresh).
  func listPath(build: SidebarBuild, items: [SidebarItem]) -> [ListPathItem] {
    guard hasMacroSpace else { return [] }
    let listed = Set(items.map { $0.id })
    if let path = servicePath(listed: listed, build: build) { return path }
    let keys = rootPathKeys(build: build)
    let root = keys.last ?? MacroSpaceTree.rootKey
    var path = keys.compactMap { key -> ListPathItem? in
      var item: ListPathItem
      if key == MacroSpaceTree.rootKey {
        item = ListPathItem(key: key, look: rowLook(of: .root), isFolder: false)
      } else if let node = listNode(for: key, build: build) ?? skeletonNode(for: key) {
        item = ListPathItem(key: key, look: rowLook(of: Self.itemKind(node)), isFolder: true)
      } else {
        return nil
      }
      item.isListed = listed.contains(AnyHashable(key))
      if key != root {
        let needing = needingYou(under: key, outside: root)
        item.needsYou = needing.count
        item.needsYouKind = Self.mostUrgentKind(needing)
      }
      return item
    }
    let above = Set(path.map { $0.key })
    for row in Self.ancestry(of: sidebarSelection, in: items) where !above.contains(row.id) {
      var item = ListPathItem(
        key: row.id, look: listRowLook(of: row), isFolder: ListNavigatorController.isFolder(row.kind))
      item.isListed = true
      path.append(item)
    }
    return path
  }

  /// Each service's row id, with its kind and the Services group it is in (the services
  /// groups design): the one map, read by the path bar and `servicesScope(of:)` (the old
  /// sidebar's stand-ins). The note that mail isn't moved is here too, for its stand-in.
  static let serviceScopes:
    [AnyHashable: (kind: SidebarItem.Kind, scope: ServicesGroupID.Scope)] = [
      AnyHashable(pacerRowID): (.pacer, .top),
      AnyHashable(auditRowID): (.audit, .top),
      AnyHashable(providersRowID): (.providers, .top),
      AnyHashable(mcpServersRowID): (.mcpServers, .top),
      AnyHashable(locationRowID): (.location, .top),
      AnyHashable(macromailRowID): (.macromail, .macrospace),
      AnyHashable(mailNotMovedRowID): (.mailNotMoved, .macrospace),
      AnyHashable(resumingRowID): (.resuming, .macrospace),
      AnyHashable(defaultProviderRowID): (.defaultProvider, .macrospace),
    ]

  /// The path to a selected service or Services group, from its id: the macrospace's name
  /// for the macrospace's group, then the group's, then the service's. Nil when neither is
  /// selected.
  func servicePath(listed: Set<AnyHashable>, build: SidebarBuild) -> [ListPathItem]? {
    guard let selection = sidebarSelection else { return nil }
    let scope: ServicesGroupID.Scope
    var service: SidebarItem.Kind?
    if let group = selection.base as? ServicesGroupID {
      scope = group.scope
    } else if let entry = Self.serviceScopes[selection] {
      service = entry.kind
      scope = entry.scope
    } else {
      return nil
    }
    var path: [ListPathItem] = []
    if scope == .macrospace {
      let key = MacroSpaceTree.rootKey
      var item = ListPathItem(key: key, look: rowLook(of: .root), isFolder: false)
      item.isListed = listed.contains(AnyHashable(key))
      let root = listRootNode(build: build).path
      if key != root {
        let needing = needingYou(under: key, outside: root)
        item.needsYou = needing.count
        item.needsYouKind = Self.mostUrgentKind(needing)
      }
      path.append(item)
    }
    let groupItem = servicesGroupItem(scope, depth: 0, build: build)
    var group = ListPathItem(key: groupItem.id, look: listRowLook(of: groupItem), isFolder: false)
    group.isListed = listed.contains(groupItem.id)
    path.append(group)
    if let service {
      var item = ListPathItem(key: selection, look: rowLook(of: service), isFolder: false)
      item.isListed = listed.contains(selection)
      path.append(item)
    }
    return path
  }

  /// The row with `id` and every row it is under, top first: each row's parent is the
  /// nearest row above it that is shallower. Empty when no row has `id`.
  static func ancestry(of id: AnyHashable?, in items: [SidebarItem]) -> [SidebarItem] {
    guard let id, var index = items.firstIndex(where: { $0.id == id }) else { return [] }
    var chain = [items[index]]
    while index > 0, let depth = chain.first?.depth, depth > 0 {
      index -= 1
      if items[index].depth < depth { chain.insert(items[index], at: 0) }
    }
    return chain
  }

  /// A click on a name: one of the list's rows is selected, as Finder's path bar does; a
  /// name above them becomes the root.
  func choosePathPart(_ item: ListPathItem) {
    if item.isListed {
      setSidebarSelection([item.key])
    } else if let key = item.key as? String {
      setListRoot(key)
    }
  }

  /// The macrospace's icon: the scratch window's symbol, or a macrospace's own icon,
  /// outlined.
  var macrospaceIcon: ListIcon {
    if anonymous != nil { return .symbol(SidebarSymbols.anonymous) }
    return .macrospace(.outline)
  }

  /// The status strip now: the active account's windows, the pacing one marked, and the
  /// words that must stay in view. While the active Claude account has no figures yet, its
  /// placeholder (`No figures yet for anthropic2`, 152921), not another source's bars; the
  /// gauge's rule (`UsageGaugeView.claudePlaceholder`).
  func statusStrip(now: Date = Date()) -> StatusStrip {
    let placeholder = UsageGaugeView.claudePlaceholder(usage)
    return StatusStrip.make(
      limits: placeholder == nil ? Self.activeLimits(usage.shownLimits) : nil,
      pacingWindow: usage.pacing?.limitingWindow, placeholder: placeholder,
      providerReports: usage.providerReportsUsage, emergency: emergencyStatus,
      quotaAgain: emergencyStatus.offersOff
        && EmergencyStatus.claudeHasQuota(usage.claudeAccounts, now: now),
      resuming: showsResuming, resumingBadge: resumingBadge, now: now)
  }

  /// The active account's figures, from the gauges' own (`UsageState.shownLimits`, the active
  /// Claude account's once the `claude-accounts` line has them): the Claude subscription's,
  /// else the first source's.
  static func activeLimits(_ newest: [MicaUsageLimits]) -> MicaUsageLimits? {
    newest.first { $0.source == MicaUsageLimits.claudeSubscription } ?? newest.first
  }
}

/// One name in the path bar.
struct ListPathItem: Equatable, Identifiable {
  /// The row's id (`SidebarItem.id`): a tree key above the list's rows.
  var key: AnyHashable
  /// The row's look, its name and icon as the list draws them.
  var look: ListRowLook
  /// A folder's or microspace's row: its icon is the folder's.
  var isFolder: Bool
  /// One of the list's rows: a click selects it, where a name above them becomes the root.
  var isListed = false
  /// Agents under this name, outside the root, that need the human: zero for the root itself.
  var needsYou = 0
  /// Their most urgent state, for the dot.
  var needsYouKind: SessionStatusKind?

  var name: String { look.name }
  var icon: ListIcon { look.icon }
  var id: AnyHashable { key }
}

/// The status strip under the path bar: a slim bar per usage window of the active account,
/// and the words that stay in view at its left (Emergency, quota again, Resuming).
struct StatusStrip: Equatable {
  /// One window's bar.
  struct Bar: Equatable, Identifiable {
    var label: String
    var percent: Int?
    /// The reset time, or `Free since 16:30` once it has passed.
    var time: String
    var level: UsageGauge.Level
    /// This window sets the pace (the pacer's limiting window).
    var setsPace: Bool
    var timeGone: Double?
    /// The window's own name (`five_hour`), the bar's key: labels may repeat.
    var window = ""

    var id: String { window }
  }

  /// A short word at the strip's left.
  enum Word: Equatable, Hashable {
    /// Agents run on the emergency provider: red; the line (`3 on fireworks`) is its help.
    case emergency(String)
    /// Agents are switched and Claude has quota again: green.
    case quotaAgain
    /// The resume queue lists something: a click shows its pane; the badge beside it.
    case resuming(Int?)

    /// Main-actor: Resuming's word is its row's title, a SwiftUI view's.
    @MainActor var text: String {
      switch self {
      case .emergency: "Emergency"
      case .quotaAgain: "Quota again"
      case .resuming: ResumingSidebarRow.title
      }
    }

    var help: String {
      switch self {
      case .emergency(let line): "\(line) (the Pacer’s pane switches them back)"
      case .quotaAgain: EmergencyStatus.quotaAgain
      case .resuming: "Agents are waiting to resume: show them"
      }
    }
  }

  var bars: [Bar] = []
  var words: [Word] = []
  /// Stands in for the bars until a session reports figures.
  var placeholder: String?
  /// The tooltip: each window in full, and when the figures were seen.
  var help = ""

  static let noFigures = "No figures yet"

  /// The bars to draw: every window's, in full; or when column 1 is too narrow for that,
  /// still every window's (the five-hour and the weekly side by side, each with its reset
  /// time), without their labels: the tooltip names them.
  func bars(narrow: Bool) -> [Bar] {
    guard narrow else { return bars }
    return bars.map { bar in
      var bar = bar
      bar.label = ""
      return bar
    }
  }

  /// The strip from the active account's figures (nil: none yet), the window the pacer
  /// names (`Pacing.limitingWindow`; without one, the figures' own limiting window), and
  /// what the words need. `placeholder` stands in for no figures (default `noFigures`).
  /// Main-actor: the gauge's wording is `UsageGaugeView`'s.
  @MainActor static func make(
    limits: MicaUsageLimits?, pacingWindow: String?, placeholder: String? = nil,
    providerReports: Bool?,
    emergency: EmergencyStatus, quotaAgain: Bool, resuming: Bool, resumingBadge: Int?, now: Date
  ) -> StatusStrip {
    var strip = StatusStrip()
    if let count = emergency.count { strip.words.append(.emergency(count)) }
    if quotaAgain { strip.words.append(.quotaAgain) }
    if resuming { strip.words.append(.resuming(resumingBadge)) }
    guard let limits else {
      strip.placeholder = placeholder ?? noFigures
      strip.help = UsageGaugeView.placeholderHelp(providerReports: providerReports)
      return strip
    }
    let gauge = UsageGauge(limits, now: now)
    let pace = pacingWindow.map(UsageGauge.label)
    // The gauge's lines are the windows in order; with none, one line for the limiting one.
    let names = limits.windows.map(\.name)
    strip.bars = gauge.lines.enumerated().map { index, line in
      Bar(
        label: line.label, percent: line.percent, time: UsageGaugeView.rowTime(line),
        level: line.level, setsPace: pace.map { $0 == line.label } ?? line.isLimiting,
        timeGone: line.timeGone,
        window: index < names.count ? names[index] : limits.limitingWindow ?? "limit")
    }
    if strip.bars.isEmpty { strip.placeholder = noFigures }
    strip.help = UsageGaugeView.help(gauge, limits: limits, now: now)
    return strip
  }
}
