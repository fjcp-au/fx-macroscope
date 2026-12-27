import MacsModel
import MacsSharedCore
import MacsSharedSwiftUI
import MicroProtocol
import SwiftUI

/// Column 0, Favourites (macs-3, fx-agents-arch's Finder look design, "The window"): a
/// source list of places, one row each, no triangles.
///
/// - **Only what you add** (`FavouriteFolders`), in the order you drag them: the macrospace,
///   folders, files (items 084230, 091433), microspaces, agents, Macromail, the Pacer, the
///   Audit trail, Providers and Resuming, each while the window has it.
/// - **Plain links** (tour finding 51): an icon and a name, no counts, badges, marks or
///   spinners; column 1 shows how each one stands.
/// - **The navigation's icons, still** (item 003115, fx-agents-arch's navigation rows
///   design): an agent the sparkle in the idle tone, a microspace the cube, a folder or file
///   Finder's icon, drawn from `AppModel.FavouriteRow.icon` (`navigationIcon`); a place keeps its own
///   symbol.
/// - **A row's menu** is the menu of the row it stands for, with Remove from Favourites
///   (macs-23, fx-agents-arch's menus redesign): `AppModel.favouriteMenuPlan`, drawn by
///   `PlanMenuItems`; then a place's own items (Macromail's, the Pace items).
/// - **Colour:** the places', microspaces' and the macrospace's symbols are in the accent
///   colour, or the words' colour on a window colour (`symbolStyle`); an agent's sparkle
///   keeps the idle tone, and Finder's icons their own colours.
/// - **The Resumer** is an ordinary favourite (item 124253): there by default, removed from
///   its menu, dragged into order, and added back from column 1's Resumer row.
/// - **A click** does what a click on the item in column 1 does (`AppModel.chooseFavourite`);
///   a reveal in another window waits the double-click interval (macs-24).
/// - **A double-click** does what one in column 1 does (`AppModel.doubleClickFavourite`): an
///   agent or a file opens alone in a new window, a folder becomes the root. It is the list's
///   `primaryAction`, so Return on the selected row does the same. A row's
///   `TapGesture(count: 2)` swallowed every single click while the app linked the macOS 15
///   SDK (item 20261205002209). Under the macOS 27 SDK it leaves single clicks alone, but
///   never sees a double-click either: the list keeps it (macs-26, `OutsideFavouriteClickTests`).
/// - **The selection** is a neutral grey, never the accent colour, even while the list has
///   the keyboard (macs-3, item 005451), so the blue icons stay readable on it: Finder's
///   sidebar's grey, its rows kept unemphasized (`GreySelection`,
///   `OutsideFavouritesHighlightTests`).
/// - **At the foot:** Share (`NavbarFooter`).
/// - **The window colour** (item 20261201002827) fills the column, up past the title bar to
///   the window controls: the band colour for the mode and the window's state
///   (`WindowColorLook.favourites`). Its rows then take the scheme that reads on it, and
///   their symbols the words' colour, since the accent colour may not read on the fill. With
///   no colour it is the system's sidebar.
struct FavouritesColumnView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.appearsActive) private var appearsActive

  var body: some View { model.within(window) { content } }

  @ViewBuilder private var content: some View {
    let look = WindowColorLook.favourites(
      model.windowColor, dark: colorScheme == .dark, active: appearsActive)
    List(selection: selection) {
      Section(Self.heading) {
        ForEach(model.windowFavouriteRows, id: \.entry) { row in
          favouriteRow(row).tag(Self.tag(row))
        }
        .onMove { [model, window] from, to in
          model.within(window) { model.moveFavourites(from, to: to) }
        }
      }
    }
    .contextMenu(forSelectionType: String.self) { _ in
      // Each row keeps its own menu (`favouriteRow`).
    } primaryAction: { [model, window] tags in
      Self.doubleClick(tags, in: model, from: window)
    }
    .listStyle(.sidebar)
    .background(GreySelection())
    .safeAreaInset(edge: .bottom) { NavbarFooter() }
    .modifier(FavouritesFill(look: look))
  }

  /// The places', microspaces' and the macrospace's symbols: the accent colour on the
  /// system's sidebar, the words' colour on the window colour. Not an agent's sparkle or
  /// Finder's icons.
  private var symbolStyle: AnyShapeStyle {
    model.windowColor == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
  }

  /// The column's heading; its width sets the column's narrowest (tour finding 57).
  static let heading = "Favourites"

  // MARK: The selection

  /// A row's tag: its entry (`favourite:<entry>`).
  static func tag(_ row: AppModel.FavouriteRow) -> String { "favourite:" + row.entry }
  static func tag(_ place: AppModel.GoPlace) -> String { "favourite:" + place.favouriteEntry }

  /// The highlighted row is where the window is: the pane's place when one shows, else the
  /// selected agent's row, else the selected folder's or the root row's, else the root's
  /// (the macrospace, or the folder that is the root).
  private var selection: Binding<String?> {
    Binding(
      get: { [model, window] in model.within(window) { Self.highlighted(model) } },
      set: { [model, window] tag in
        guard let tag else { return }
        let byClick = AppModel.isClick(NSApp.currentEvent)
        model.within(window) {
          if byClick {
            model.selectByClick { Self.choose(tag, in: model) }
          } else {
            Self.choose(tag, in: model)
          }
        }
      })
  }

  static func highlighted(_ model: AppModel) -> String? {
    let rows = model.windowFavouriteRows
    let shown: AppModel.FavouriteRow? = {
      if let place = model.shownGoPlace { return rows.first { $0.kind == .place(place) } }
      // A shown viewer may sit over a selected agent (in the real window the agent's row won
      // here), and opening it leaves no tree key: its file's own favourite, if it is one,
      // is the highlighted one (141211).
      if let id = model.macroWindow.selectedViewerID,
        let file = model.viewer(id)?.fileURL?.resolvingSymlinksInPath(),
        let row = rows.first(where: {
          if case .folder(let favourite) = $0.kind, !favourite.isFolder {
            favourite.url.resolvingSymlinksInPath() == file
          } else {
            false
          }
        })
      {
        return row
      }
      if let id = model.store.selectedSessionID,
        let agent = rows.first(where: {
          if case .agent(_, let session) = $0.kind { session == id } else { false }
        })
      {
        return agent
      }
      if let key = model.macroWindow.selectedTreeKey {
        if key == MacroSpaceTree.rootKey, let row = rows.first(where: { $0.kind == .place(.macrospace) }) {
          return row
        }
        if let row = rows.first(where: { if case .folder(let favourite) = $0.kind { favourite.key == key } else { false } }) {
          return row
        }
      }
      let root = model.shownListRoot
      if root == MacroSpaceTree.rootKey { return rows.first { $0.kind == .place(.macrospace) } }
      return rows.first { if case .folder(let favourite) = $0.kind { favourite.key == root } else { false } }
    }()
    return shown.map(tag)
  }

  /// A click on a row: its place, its folder as the root, or its agent.
  static func choose(_ tag: String, in model: AppModel) {
    guard let row = model.windowFavouriteRows.first(where: { Self.tag($0) == tag }) else { return }
    model.chooseFavourite(row)
  }

  /// The list's primary action, a double-click (or Return) on a row: `tags` is that row's.
  static func doubleClick(_ tags: Set<String>, in model: AppModel, from window: MacroWindow?) {
    guard tags.count == 1, let tag = tags.first,
      let row = model.within(window, { model.windowFavouriteRows.first { Self.tag($0) == tag } })
    else { return }
    model.doubleClickFavourite(row, from: window)
  }

  // MARK: The rows

  /// A row, its symbol in `symbolStyle`, with the menu of the row it stands for.
  @ViewBuilder private func favouriteRow(_ row: AppModel.FavouriteRow) -> some View {
    Group {
      if model.renamingFavourite == row.entry {
        FavouriteLabelField(
          start: row.label ?? targetName(row),
          commit: { [model, window] text in
            model.within(window) { model.renameFavourite(row.entry, to: text) }
          },
          cancel: { [model] in model.renamingFavourite = nil })
      } else {
        switch row.kind {
        case .place(let place): placeRow(place, label: row.label)
        case .folder(let favourite): folderRow(favourite, icon: row.icon, label: row.label)
        case .agent(let name, let id): agentRow(name: name, id: id, icon: row.icon, label: row.label)
        }
      }
    }
    .contextMenu {
      PlanMenuItems(
        plan: { [model, window] in model.within(window) { model.favouriteMenuPlan(row) } },
        perform: { [model, window] entry in model.within(window) { model.perform(entry) } },
        adopt: { [model, window] file, session in model.within(window) { model.adopt(file, into: session) } })
      if let own = model.within(window, { Self.ownItems(for: row, in: model) }) {
        Divider()
        ownItems(own)
      }
    }
  }

  // MARK: The rows' menu

  /// A place's own items, after its row's plan: the Services rows' own actions, which have
  /// no menu bar home (the menus redesign's exceptions).
  enum OwnItems: Equatable {
    /// The Macromail place's own items (`MacromailActions`).
    case macromail
    /// The Pacer's Pace items.
    case pace
  }

  /// A row's own items, where it has any now. What can't act is hidden, not greyed
  /// (macs-13): the Macromail items with neither a mover running nor a root, the Pace items
  /// while the pacer can't change.
  static func ownItems(
    for kind: AppModel.FavouriteRow.Kind, macromailHasItems: Bool, paceCanChange: Bool
  ) -> OwnItems? {
    switch kind {
    case .place(.macromail): macromailHasItems ? .macromail : nil
    case .place(.pacer): paceCanChange ? .pace : nil
    default: nil
    }
  }

  /// `row`'s own items as the model stands now.
  static func ownItems(for row: AppModel.FavouriteRow, in model: AppModel) -> OwnItems? {
    let macromail = model.macromail
    let paceCanChange = row.kind == .place(.pacer) && model.pacerPane().menuEnabled
    return ownItems(
      for: row.kind, macromailHasItems: macromail.isRunning || macromail.root != nil,
      paceCanChange: paceCanChange)
  }

  @ViewBuilder private func ownItems(_ own: OwnItems) -> some View {
    switch own {
    case .macromail: MacromailActions(model: model)
    case .pace: PaceMenuItems.items(model.pacerPane().menu, change: model.changePacing)
    }
  }

  /// An agent: the navigation's sparkle, still, its name; dimmed while it isn't listed.
  private func agentRow(
    name: String, id: Session.ID?, icon: AppModel.FavouriteRow.Icon?, label: String?
  ) -> some View {
    Label {
      Text(label ?? name)
        .lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(id == nil ? .secondary : .primary)
    } icon: {
      navigationIcon(icon)
    }
    .help(id == nil ? Self.agentGoneNote : name)
  }

  /// A favourite's icon as the navigation draws it, from the row's tested `icon`, so the
  /// drawing can't drift from it (item 003115).
  @ViewBuilder private func navigationIcon(_ icon: AppModel.FavouriteRow.Icon?) -> some View {
    switch icon {
    case .agent: RowIcon(look: Self.agentLook, still: true)
    case .microspace: Image(systemName: SidebarSymbols.microspace).foregroundStyle(symbolStyle)
    case .finder(let url, let isFolder): Image(nsImage: FileIcons.icon(for: url, isFolder: isFolder))
    case nil: EmptyView()
    }
  }

  /// An agent favourite's icon: the idle tone, whatever the agent's state, as the agent
  /// states design draws it (item 003115).
  static let agentLook = AgentStatus.idle.look()

  static let agentGoneNote = "This agent isn't listed now: it may be archived or deleted"

  /// A place's link: its symbol and its name, nothing that changes with its state (tour
  /// finding 51), Resuming's included: its state shows in column 1 only (tour finding 80).
  @ViewBuilder private func placeRow(_ place: AppModel.GoPlace, label: String?) -> some View {
    switch place {
    case .macrospace:
      Label {
        Text(label ?? model.displayName).lineLimit(1).truncationMode(.middle)
      } icon: {
        SidebarIcon(icon: model.macrospaceIcon).foregroundStyle(symbolStyle)
      }
    case .macromail: link(label ?? MacromailRow.title, symbol: MacromailRow.symbol)
    case .pacer: link(label ?? PacerPane.title, symbol: PacerSidebarRow.symbol)
    case .audit: link(label ?? AuditSidebarRow.title, symbol: SidebarSymbols.audit)
    case .providers: link(label ?? ProvidersRow.rowTitle, symbol: SidebarSymbols.providers)
    case .mcpServers: link(label ?? McpServersRow.title, symbol: SidebarSymbols.mcpServers)
    case .defaultProvider:
      link(label ?? DefaultProviderRow.title, symbol: SidebarSymbols.defaultProvider)
    case .resuming: link(label ?? ResumingSidebarRow.title, symbol: ResumingSidebarRow.symbol)
    case .location:
      // Never faded (the navigation states design); its tooltip is what the agents see.
      let look = model.locationRowLook
      Label {
        Text(label ?? look.name).lineLimit(1)
          .help(look.help)
      } icon: {
        Image(systemName: LocationRow.symbol).foregroundStyle(symbolStyle)
      }
    }
  }

  private func link(_ title: String, symbol: String) -> some View {
    Label {
      Text(title).lineLimit(1)
    } icon: {
      Image(systemName: symbol).foregroundStyle(symbolStyle)
    }
  }

  private func folderRow(
    _ favourite: AppModel.Favourite, icon: AppModel.FavouriteRow.Icon?, label: String?
  ) -> some View {
    Label {
      Text(label ?? favourite.name)
        .lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(favourite.exists ? .primary : .secondary)
    } icon: {
      navigationIcon(icon)
    }
    .help(
      favourite.exists
        ? favourite.url.path
        : "\(favourite.url.path)\n\(favourite.isFolder ? NavbarView.folderGoneNote : Self.fileGoneNote)")
  }

  /// The name the field starts from with no label: the target's own.
  private func targetName(_ row: AppModel.FavouriteRow) -> String {
    switch row.kind {
    case .place(let place):
      switch place {
      case .macrospace: model.displayName
      case .macromail: MacromailRow.title
      case .pacer: PacerPane.title
      case .audit: AuditSidebarRow.title
      case .providers: ProvidersRow.rowTitle
      case .mcpServers: McpServersRow.title
      case .defaultProvider: DefaultProviderRow.title
      case .resuming: ResumingSidebarRow.title
      case .location: model.locationRowLook.name
      }
    case .folder(let favourite): favourite.name
    case .agent(let name, _): name
    }
  }

  static let fileGoneNote = "Its file isn't on disk"

  static func needsYouHelp(_ count: Int) -> String {
    count == 1
      ? "An agent outside this folder needs you"
      : "\(count) agents outside this folder need you"
  }

  /// The Providers row's words' colour: the gauge's rule, red for the emergency words, and
  /// faint while greyed.
  static func style(_ row: ProvidersRow) -> AnyShapeStyle {
    if row.isGreyed { return AnyShapeStyle(.tertiary) }
    switch row.tint {
    case .normal: return AnyShapeStyle(.secondary)
    case .warning: return AnyShapeStyle(Color.orange)
    case .error: return AnyShapeStyle(Color.red)
    }
  }

}

/// The Favourites column's background, always solid (item 091502): the window colour, with
/// the rows in the scheme that reads on it; with no colour, the sidebar's material over the
/// window background, blended within the window, so nothing behind the window shows through.
struct FavouritesFill: ViewModifier {
  let look: WindowColorLook.FavouritesLook?

  func body(content: Content) -> some View {
    if let look {
      content
        .scrollContentBackground(.hidden)
        .environment(\.colorScheme, look.scheme)
        .background { look.fill.ignoresSafeArea() }
    } else {
      content
        .scrollContentBackground(.hidden)
        .background {
          ZStack {
            Color(nsColor: .windowBackgroundColor)
            SidebarMaterial()
          }
          .ignoresSafeArea()
        }
    }
  }
}

/// The sidebar's material, blended with what the window draws under it rather than with
/// what is behind the window (AppKit's sidebar blends behind the window, so a colour under
/// the window showed through).
struct SidebarMaterial: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .sidebar
    view.blendingMode = .withinWindow
    view.state = .followsWindowActiveState
    return view
  }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The field that edits a favourite's label in its row (104209): Return or a click away
/// keeps it, Escape leaves it as it was; an empty one brings the target's name back.
struct FavouriteLabelField: View {
  let start: String
  let commit: (String) -> Void
  let cancel: () -> Void
  @State private var text = ""
  @FocusState private var focused: Bool
  @State private var done = false

  var body: some View {
    TextField("Name", text: $text)
      .textFieldStyle(.roundedBorder)
      .focused($focused)
      .onSubmit { finish { commit(text) } }
      .onExitCommand { finish(cancel) }
      .onChange(of: focused) { _, now in
        if !now { finish { commit(text) } }
      }
      .onAppear {
        text = start
        focused = true
      }
  }

  /// Ends the edit once, whichever way it ends first.
  private func finish(_ action: () -> Void) {
    guard !done else { return }
    done = true
    action()
  }
}
