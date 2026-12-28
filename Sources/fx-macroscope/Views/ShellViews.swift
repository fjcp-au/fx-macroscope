import AppKit
import MacroHarness
import MacsSharedSwiftUI
import MacsTerminal
import SwiftUI

// A shell shown in the window (macs-9, "shells out of the panes"; fx-agents-arch's
// `docs/background-tasks-design.md`): in the main column, under a header with the agent's
// and the shell's names, or in a side slot, under its own. Each shell has one terminal
// view in each window (macs-21), which the host it shows in there takes
// (`ShellTerminalHost`); every window can show the shell at once.

/// A shell's terminal view in its window, in SwiftUI (`ShellTerminal.hostView(in:)`): the
/// host moves it into its own view with `addSubview`, keeping its screen and scrollback,
/// so within a window a shell is never drawn twice and never caught up. A shown host
/// (`paneShown`) takes the view from a holder that isn't showing; a hidden one takes it
/// only when no host has it. Two shown hosts of one shell in a window (a side slot and the
/// main column) never take from each other, so they never pass it back and forth (094904);
/// a host made while shown takes it once, whatever holds it. A host that was refused asks
/// again when its holder lets go (`Refused`). Another window has a view of its own
/// (macs-21).
struct ShellTerminalHost: NSViewRepresentable {
  let terminal: ShellTerminal
  /// The window it shows in (`WindowPanels.id`): always one, so two windows never share a
  /// view, and a closed window's view goes with it (`dropHostView(in:)`).
  let window: UUID

  func makeNSView(context: Context) -> NSView {
    let container = NSView()
    let shown = context.environment.paneShown
    Shown.set(container, terminal: terminal, window: window, shown: shown)
    claim(into: container, shown: shown, fresh: true)
    return container
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    let shown = context.environment.paneShown
    Shown.set(nsView, terminal: terminal, window: window, shown: shown)
    claim(into: nsView, shown: shown, fresh: false)
    // A host that stops showing lets the refused ones have the view.
    if !shown, let view = nsView.subviews.first { Refused.retry(view, yielding: nsView) }
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
    Refused.forget(nsView)
    Shown.remove(nsView)
    // Only what is still here: a view another host has taken stays with it.
    let held = nsView.subviews
    for view in held { MemoryLog.shared.remove(view, why: "dismantled") }
    for view in held { Refused.retry(view, yielding: nil) }
  }

  private func claim(into container: NSView, shown: Bool, fresh: Bool, yielding: NSView? = nil) {
    // Only a shown host makes the view; a hidden one takes what is there, or nothing, so a
    // view dropped for want of a shown host is not made again (225958).
    let hosted: ShellTerminalView
    if shown {
      hosted = terminal.hostView(in: window)
    } else if let existing = terminal.hostedView(in: window) {
      hosted = existing
    } else {
      return
    }
    let view = hosted.view
    guard view.superview !== container else { return }
    let holder = view.superview
    let holderShowing = holder.map { $0 !== yielding && Self.isShowing($0) } ?? false
    guard
      Self.takes(shown: shown, held: holder != nil, holderShowing: holderShowing, fresh: fresh)
    else {
      Refused.add(view, container: container, shown: shown) { [self, weak container] yielding in
        guard let container else { return }
        claim(into: container, shown: shown, fresh: false, yielding: yielding)
      }
      return
    }
    Refused.forget(container)
    // Another shell's view, from before this host was handed this one.
    for other in container.subviews { other.removeFromSuperview() }
    if view.superview != nil { MemoryLog.shared.remove(view, why: "taken") }
    view.frame = container.bounds
    view.autoresizingMask = [.width, .height]
    container.addSubview(view)
  }

  /// Whether a host takes its shell's view: when no host holds it; when it is shown and the
  /// holder isn't showing; or when it was just made shown (`fresh`), whatever holds it.
  /// Two shown hosts, or two hidden ones, never take from each other.
  static func takes(shown: Bool, held: Bool, holderShowing: Bool, fresh: Bool = false) -> Bool {
    !held || (shown && (fresh || !holderShowing))
  }

  /// A holder's container shows when nothing above it is hidden and it is in a window, or
  /// is brand new and not yet placed (`makeNSView`), so the old host can't take back what
  /// the newer one just took.
  static func isShowing(_ container: NSView) -> Bool {
    !container.isHiddenOrHasHiddenAncestor && (container.window != nil || container.superview == nil)
  }

  /// Each host's `paneShown`, per shell and window (225958). Hidden panes stay mounted and
  /// faded, so a holder in one still passes `isShowing`; `paneShown` is what says no one
  /// looks. When every host of a shell in a window is hidden or gone, the window's view of
  /// it is dropped, on the next main-queue turn (a hide then a show at once drops nothing).
  /// The view is rebuilt from the shell's replay log when a shown host asks.
  @MainActor
  enum Shown {
    private final class Entry {
      weak var container: NSView?
      weak var terminal: ShellTerminal?
      let window: UUID
      var shown: Bool
      init(container: NSView, terminal: ShellTerminal, window: UUID, shown: Bool) {
        self.container = container
        self.terminal = terminal
        self.window = window
        self.shown = shown
      }
    }
    private static var entries: [ObjectIdentifier: Entry] = [:]

    static func set(_ container: NSView, terminal: ShellTerminal, window: UUID, shown: Bool) {
      let key = ObjectIdentifier(container)
      if let entry = entries[key], entry.container === container {
        // A host handed another shell (a tab switch reuses the container) leaves the old
        // one: its view may now have no shown host.
        if entry.terminal !== terminal || entry.window != window {
          if let old = entry.terminal { scheduleCheck(old, entry.window) }
          entries[key] = Entry(container: container, terminal: terminal, window: window, shown: shown)
        } else {
          entry.shown = shown
        }
      } else {
        entries[key] = Entry(container: container, terminal: terminal, window: window, shown: shown)
      }
      if !shown { scheduleCheck(terminal, window) }
    }

    static func remove(_ container: NSView) {
      guard let entry = entries.removeValue(forKey: ObjectIdentifier(container)) else { return }
      if let terminal = entry.terminal { scheduleCheck(terminal, entry.window) }
    }

    /// Whether any live host of `terminal` in `window` is shown.
    static func anyShown(_ terminal: ShellTerminal, in window: UUID) -> Bool {
      entries.values.contains {
        $0.container != nil && $0.terminal === terminal && $0.window == window && $0.shown
      }
    }

    private static func scheduleCheck(_ terminal: ShellTerminal, _ window: UUID) {
      DispatchQueue.main.async { [weak terminal] in
        MainActor.assumeIsolated {
          guard let terminal else { return }
          release(terminal, in: window)
        }
      }
    }

    /// Drops the window's view of the shell when no host of it shows.
    static func release(_ terminal: ShellTerminal, in window: UUID) {
      entries = entries.filter { $0.value.container != nil }
      guard !anyShown(terminal, in: window), let view = terminal.hostedView(in: window) else {
        return
      }
      Refused.clear(view.view)
      terminal.dropHostView(in: window)
    }
  }

  /// The refused hosts of `view`, for tests.
  static func refusedCount(_ view: NSView) -> Int { Refused.count(view) }

  /// The hosts refused a shell's view, by the view: each is asked again when the holder
  /// lets go, so none stays blank until an unrelated update.
  @MainActor
  enum Refused {
    private final class Entry {
      weak var container: NSView?
      var shown: Bool
      var retry: (NSView?) -> Void
      init(container: NSView, shown: Bool, retry: @escaping (NSView?) -> Void) {
        self.container = container
        self.shown = shown
        self.retry = retry
      }
    }
    private static var entries: [ObjectIdentifier: [Entry]] = [:]

    static func add(
      _ view: NSView, container: NSView, shown: Bool, retry: @escaping (NSView?) -> Void
    ) {
      let key = ObjectIdentifier(view)
      var list = (entries[key] ?? []).filter { $0.container != nil }
      if let entry = list.first(where: { $0.container === container }) {
        entry.shown = shown
        entry.retry = retry
      } else {
        list.append(Entry(container: container, shown: shown, retry: retry))
      }
      entries[key] = list
    }

    static func count(_ view: NSView) -> Int {
      (entries[ObjectIdentifier(view)] ?? []).filter { $0.container != nil }.count
    }

    /// The view is dropped: its refused hosts ask again only for a view a shown host makes.
    static func clear(_ view: NSView) { entries[ObjectIdentifier(view)] = nil }

    /// This host took the view, or is going.
    static func forget(_ container: NSView) {
      for (key, list) in entries {
        let kept = list.filter { $0.container != nil && $0.container !== container }
        entries[key] = kept.isEmpty ? nil : kept
      }
    }

    /// Asks the refused hosts again, the shown ones first; `yielding` is the holder that is
    /// letting go.
    static func retry(_ view: NSView, yielding: NSView?) {
      let key = ObjectIdentifier(view)
      guard let list = entries[key] else { return }
      for entry in list.sorted(by: { $0.shown && !$1.shown }) where entry.container != nil {
        entry.retry(yielding)
      }
    }
  }
}

/// A shell row's shell in the main column, full width: its header, its terminal, and
/// its composer (macs-8).
struct MainShellView: View {
  let pane: ProtocolPane
  let name: String
  /// The agent's name, as its row shows it.
  let agent: String
  /// The panels of the window showing it: its ↗ (Open Panel in New Window) and its
  /// right-click Open in New Window. None in a column (a file agent's), which has no
  /// pop-out or main-column shell of its own.
  var window: WindowPanels?
  /// Open in Content Panel: the window moves the shell to a slot.
  let showInSide: () -> Void
  @Environment(MacroWindow.self) private var macroWindow: MacroWindow?

  /// The window whose view of the shell the host takes: its panels', else the window it is
  /// drawn in (a column passes no panels). Nil only outside every window.
  static func hostWindow(panels: WindowPanels?, in macroWindow: MacroWindow?) -> UUID? {
    panels?.id ?? macroWindow?.panels.id
  }

  var body: some View {
    let shell = pane.shells.shell(name)
    let place = pane.agentID.map { ShellPlace(owner: $0, name: name) }
    VStack(spacing: 0) {
      ShellHeader(
        agent: agent, name: name, shell: shell, showInSide: showInSide,
        stop: { pane.shells.stop(name) },
        closeShell: name == HarnessShell.firstName ? nil : { pane.shells.close(name) },
        closeNeedsAsking: pane.shells.closeNeedsAsking(name),
        popOut: place.flatMap { place in
          window?.onPopOutShell.map { popOut in { popOut(place) } }
        },
        moveShell: place.flatMap { place in
          window?.onMoveShell.map { move in { move(place) } }
        })
      Divider()
      if let host = Self.hostWindow(panels: window, in: macroWindow) {
        ShellTerminalHost(terminal: pane.shells.terminal(name), window: host)
      } else {
        Color.clear
      }
      Divider()
      ShellComposer(pane: pane, name: name)
    }
    .background(ColumnsBackground.swiftUI)
    .onAppear { pane.shells.shown(name) }
    .onChange(of: name) { _, name in pane.shells.shown(name) }
  }
}

/// A shell's column header (`ColumnHeader`, design 5): the terminal icon, the agent's name
/// and the shell's (red for `!`), its command's state and age as its row shows them
/// (macs-10), then its actions: Stop Now (while the command can stop), Open in Content Panel
/// (in the main column) and Close Shell (not for shell 1; it asks first while a command runs);
/// in a slot, the slot's × on hover. Its right-click menu is `contextItems(for:)`.
struct ShellHeader: View {
  let agent: String
  let name: String
  /// The shell as the summary lists it; nil once it has closed.
  var shell: HarnessShell?
  /// Open in Content Panel; nil in a slot.
  var showInSide: (() -> Void)?
  /// Stop, offered while `shell.canStop`.
  var stop: (() -> Void)?
  /// Close Shell; nil for shell 1.
  var closeShell: (() -> Void)?
  /// Close Shell asks first: a command runs.
  var closeNeedsAsking = false
  /// Empties the slot; nil in the main column.
  var closeSlot: (() -> Void)?
  /// Open Panel in New Window (102328), on hover; nil where it can't go.
  var popOut: (() -> Void)?
  /// The right-click Open in New Window: this shell with its agent, alone in a new window;
  /// nil where it can't go.
  var moveShell: (() -> Void)?

  @State private var askingClose = false
  /// A tab's column (D5): the tab has the names, so the command's state moves to the
  /// actions.
  @Environment(\.columnInTab) private var inTab

  var canStop: Bool { stop != nil && shell?.canStop == true }

  private func askClose() {
    if closeNeedsAsking { askingClose = true } else { closeShell?() }
  }

  /// The header's right-click menu (macs-34; macs-23, fx-agents-arch's menus redesign): what
  /// applies, in groups in the menu's order: [Open in Content Panel, Open in New Window] /
  /// [Stop Now] / [Copy Command] / [Close Shell]. What doesn't apply is hidden, not greyed
  /// (the agent-menus design, decision 2).
  static func contextItems(for header: ShellHeader) -> [[RowCommand]] {
    var offered: [RowCommand] = []
    if header.showInSide != nil { offered.append(.openInContentPanel) }
    if header.moveShell != nil { offered.append(.openInNewWindow) }
    if header.canStop { offered.append(.stopNow) }
    if ShellCommandLook.copyText(header.shell) != nil { offered.append(.copyCommand) }
    if header.closeShell != nil { offered.append(.closeShell) }
    return RowCommand.groups(offered)
  }

  /// A header menu item's title: the menu bar's (macs-23). Open in New Window moves the
  /// shell with its agent (`onMoveShell`), a right-click-only exception (102328).
  static func title(of command: RowCommand) -> String {
    switch command {
    case .openInContentPanel: AppModel.openInContentPanelTitle
    case .openInNewWindow: AppModel.openInNewWindowTitle
    case .stopNow: ShellCommandLook.stopTitle
    case .copyCommand: ShellCommandLook.copyTitle
    case .closeShell: SlotHeader.closeShellTitle
    default: ""
    }
  }

  /// Runs a header menu item.
  private func perform(_ command: RowCommand) {
    switch command {
    case .openInContentPanel: showInSide?()
    case .openInNewWindow: moveShell?()
    case .stopNow: stop?()
    case .copyCommand: if let text = ShellCommandLook.copyText(shell) { ShellCommandLook.copy(text) }
    case .closeShell: askClose()
    default: break
    }
  }

  var body: some View {
    ColumnHeader(
      symbol: SidebarSymbols.shell,
      close: closeSlot.map { ColumnHeaderClose(title: SlotHeader.closeTitle, action: $0) },
      popOut: popOut.map { ColumnHeaderClose(title: SlotHeader.popOutTitle, action: $0) }
    ) {
      ColumnHeaderTitle(title: agent)
      Text("·").foregroundStyle(.secondary)
      // the name plain: the triangle says the shell is unsandboxed (red means "needs you")
      ShellLabelView(name: name, label: shell?.label)
      if !inTab { ShellCommandStatus(shell: shell) }
    } actions: {
      if inTab { ShellCommandStatus(shell: shell) }
      if canStop, let stop {
        Button(action: stop) { Image(systemName: "stop.fill") }
          .buttonStyle(.borderless)
          .help("Stop the running command (a ^C)")
          .accessibilityLabel(ShellCommandLook.stopTitle)
      }
      if let showInSide {
        Button(action: showInSide) { Image(systemName: "sidebar.right") }
          .buttonStyle(.borderless)
          .help(SlotHeader.showTitle)
          .accessibilityLabel(SlotHeader.showTitle)
      }
      if closeShell != nil {
        Button(action: askClose) { Image(systemName: "xmark.circle") }
          .buttonStyle(.borderless)
          .help(ShellLabelView.closeWords(name, label: shell?.label))
          .accessibilityLabel(ShellLabelView.closeWords(name, label: shell?.label))
      }
    }
    .contextMenu {
      let groups = Self.contextItems(for: self)
      ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
        if index > 0 { Divider() }
        ForEach(group, id: \.self) { command in
          Button(Self.title(of: command)) { perform(command) }
        }
      }
      // No Close Content Column here (macs-14, after the tour's finding 35): the slot's ×.
    }
    .shellCloseConfirmation(name: name, isPresented: $askingClose) { closeShell?() }
    .accessibilityLabel(
      ShellLabelView.title(agent: agent, shell: ShellLabelView.words(name, label: shell?.label)))
  }
}

/// The words of the slots' menu items and buttons.
enum SlotHeader {
  /// The header's button that opens the shell in the content panel: File's title (macs-23;
  /// Show in Content Column before).
  static let showTitle = AppModel.openInContentPanelTitle
  static let closeTitle = "Close Content Column"
  static let closeShellTitle = "Close Shell"
  /// A shell's pop-out (macs-6): Open Panel in New Window since 102328, the whole panel.
  static let popOutTitle = AppModel.openPanelInNewWindowTitle
  static let newShellTitle = "New Shell"
  static let newUnsandboxedShellTitle = "New Unsandboxed Shell"
}

/// A shell's command as its row and header show it (macs-10, `ShellCommandLook`): the
/// command's text (monospaced, cut in the middle), its age on a one-minute tick counted from
/// `started` (so a minute boundary is the command's own, and no traffic), and its state's
/// mark and words; idle, "idle", dimmed.
struct ShellCommandStatus: View {
  let shell: HarnessShell?
  /// The command's text shows (the row and the header; off where there's no room).
  var showsText = true

  var body: some View {
    let look = ShellCommandLook(shell)
    HStack(spacing: 4) {
      if showsText, let text = look.text {
        Text(text)
          .font(.system(.callout, design: .monospaced))
          .lineLimit(1)
          .truncationMode(.middle)
          .layoutPriority(-1)
      }
      if look.showsAge {
        TimelineView(.periodic(from: shell?.command?.started ?? .now, by: 60)) { context in
          if let age = look.age(of: shell, now: context.date) {
            Text(age).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
          }
        }
        .fixedSize()
      }
      switch look.mark {
      case .none: EmptyView()
      case .spinner: ProgressView().controlSize(.mini)
      case .symbol(let name):
        Image(systemName: name)
          .imageScale(.small)
          .foregroundStyle(look.problem ? Color.red : look.tone?.color ?? Color.secondary)
      }
      if let words = look.words {
        Text(words)
          .foregroundStyle(look.problem ? Color.red : Color.secondary)
          .lineLimit(1)
          .fixedSize()
      }
    }
    .font(.callout)
    .opacity(look.dimmed ? 0.6 : 1)
    .help(ShellCommandLook.help(shell))
  }
}

extension View {
  /// Close Shell's question while a command runs or its output waits to be collected
  /// (macs-10, S7): Close Shell, or Cancel.
  func shellCloseConfirmation(
    name: String, isPresented: Binding<Bool>, close: @escaping () -> Void
  ) -> some View {
    confirmationDialog(
      ShellCommandLook.closeQuestion(name), isPresented: isPresented, titleVisibility: .visible
    ) {
      Button(SlotHeader.closeShellTitle, role: .destructive, action: close)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(ShellCommandLook.closeMessage)
    }
  }
}

/// An agent row's badge (macs-10, S7): a small gear and how many background commands its
/// shells hold.
struct BackgroundCommandsBadge: View {
  let count: Int

  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: "gearshape").imageScale(.small)
      Text("\(count)").monospacedDigit()
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .fixedSize()
    .help(ShellCommandLook.badgeHelp(count))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(ShellCommandLook.badgeHelp(count))
  }
}
