import SwiftUI
import MacroHarness
import MacsModel
import MacsTerminal

/// A file session's pane, laid out as a folder session's (v1.128.0; fx-agents-arch's
/// `docs/session-layout-design.md`): on the left the transcript of the live agent attached
/// to the file (084222) with the composer under it, only while the file's "agent shown"
/// switch is on (103321), else the file alone; on the right the file (editor or viewer;
/// View and Edit tabs for a file open in both). The file is the window's slot 1 while
/// this agent is selected (macs-9): the slots show slot 2 beside it. The split is dragged, and
/// remembered per kind (`FileSessionLayout`); the View menu's Hide/Show
/// Transcript hides and shows the transcript. The agent's shells are sidebar rows: one
/// selected shows over the conversation. The harness's word about the view shows quietly
/// over it. In Tabs (S9 part B) one bar holds the main column's tab, the file's and the
/// slots', over the one in front. The file's tabs have a Terminal tab that shows the
/// attached agent's shell in the file's place (`AppModel+AttachedAgents.swift`). An
/// attached agent's column (macs-30) draws it with the agent it is given. While the agent's
/// Tool Calls tab shows (design 133730), it is a tab of the right side after the file's, in
/// the file's place while in front.
struct FileSessionPaneView: View {
  /// The file's first session: its agent, its row.
  let viewer: ViewerSession
  /// The file's sessions it shows: in the side panel its viewer, or its editor alone once
  /// Edit flipped it in place (`AppModel.sidePanelFiles`, 122511), none while it has no
  /// viewer; in a column,
  /// the session the column shows.
  let files: [ViewerSession]
  let isSelected: Bool
  /// The panels of the window showing it, for the slots: the main window's, or its agent
  /// window's own (macs-6).
  var window: WindowPanels?
  /// The attached agent whose column this is (macs-30): drawn beside its file's view
  /// there, in place of the one `attachedAgent(beside:)` finds for the side panel.
  var agent: (session: Session, pane: ProtocolPane)?
  @State private var layout = FileSessionLayout.shared
  @Environment(\.paneShown) private var paneShown
  /// A strip column's close and title drag (044915): its conversation's header takes them,
  /// and the file's beside it does not.
  @Environment(\.columnChrome) private var chrome
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var macroWindow: MacroWindow?

  /// The agent's pop-out, Open Panel in New Window (102328): the whole panel of the window
  /// it is drawn in; none outside a window's panels.
  private var popOut: (() -> Void)? {
    guard window != nil else { return nil }
    return { [model, macroWindow] in
      model.openPanelInNewWindow(from: macroWindow ?? model.macroWindow)
    }
  }

  /// The session whose tab is in front; the first shown when that tab is left out (an
  /// editor in a column).
  private var front: ViewerSession {
    files.first { $0.kind == viewer.frontKind } ?? files.first ?? viewer
  }

  var body: some View {
    let split = FileSessionLayout.Split(front.kind)
    // Its own window's: a column there shows the agent instead (macs-20).
    let attached = agent ?? model.within(macroWindow) { model.attachedAgent(beside: viewer) }
    // The agent shows beside the file only while its switch is on (103321).
    let agentShown = attached != nil && model.within(macroWindow) { model.isAgentShown(beside: viewer) }
    let agentPane = agentShown ? attached?.pane : nil
    let panels = AgentPanels.file(viewer, files: files, window: window, pane: agentPane)
    let title = attached.map { AttachedFile.agentName(of: $0.session) } ?? viewer.name
    // A file alone has no tab bar, whatever arrangement it was saved in (103321).
    let tabs = panels.drawsTabs
    let visible = PanelFront.visible(arrangement: tabs ? .tabs : .columns, front: panels.front)
    let showsBoth = layout.isShown(split) && panels.hasConversation
    VStack(spacing: 0) {
      if let status = model.within(macroWindow, { model.fileStartStatus(of: viewer) }) {
        FileStartStrip(text: status)
      }
      // In Tabs the row's bar has this pane's tabs (`ItemRowView`, 153923).
      SessionSplitView(
        split: split,
        showsBoth: showsBoth,
        keepsLeft: false,
        hasLeft: agentShown,
        arrangement: tabs ? .tabs : .columns,
        tabsShow: visible,
        help: "Drag to resize the transcript and the file",
        label: "Split between the file's transcript and the file"
      ) {
        if let attached, agentShown {
          let pane = attached.pane
          let shell = panels.mainShell
          ZStack {
            VStack(spacing: 0) {
              if !tabs {
                ConversationColumnHeader(
                  title: title,
                  progress: panels.progress,
                  toolCallsShown: panels.toolCallsShown,
                  toggleToolCalls: { panels.toggleToolCalls() },
                  chrome: chrome)
                Divider()
              }
              AgentPaneBody(pane: pane)
            }
            .panelShown(shell == nil)
            if let shell {
              MainShellView(
                pane: pane, name: shell, agent: title, window: window,
                showInSide: {
                  window?.onShowInSide?(ShellPlace(owner: attached.session.id, name: shell))
                })
            }
          }
        }
      } right: {
        if files.isEmpty {
          // No session to draw (macs-30 / 122511): the viewer is opening,
          // or has ended, and a click on the row opens another (`giveSidePanelViewer`).
          ContentUnavailableView {
            Label(viewer.name, systemImage: "doc")
          } description: {
            Text("The side panel shows its viewer: a click on its row opens one.")
          }
        } else {
          FileView(
            viewer: viewer, files: files, front: front,
            isSelected: isSelected && visible.right, showsBar: !tabs,
            terminal: (agentShown ? attached : nil).map {
              AttachedTerminal(pane: $0.pane, agent: title, window: window)
            })
          // The conversation's header has the column's chrome; with the transcript hidden,
          // or a shell over it, the file's header takes it. In Tabs the row column draws
          // its own (`RowColumnLook.ownsHeader`), so the file's takes none.
          .environment(\.columnChrome, tabs || (showsBoth && panels.mainShell == nil) ? nil : chrome)
        }
      }
    }
    // Opaque over the deck, the Tabs bar and its divider too, not only the split: the
    // bar was clear, so its leftmost tab was drawn over the agent pane behind, that pane's
    // title under it (the human, 29 Nov, backlog `20261129011207`).
    .background(ColumnsBackground.swiftUI)
    .overlay(alignment: .topTrailing) {
      if attached != nil { AgentShownButton(viewer: viewer, shown: agentShown) }
    }
    .onChange(of: panels.layoutKey, initial: true) { _, _ in panels.saveUnsavedArrangement() }
    // Another agent beside the file, or none, opens on the file, not the last one's terminal.
    .onChange(of: attached?.session.id) { _, _ in model.showAttachedTerminal(false, of: viewer) }
    .onChange(of: panels.front) { _, _ in
      guard tabs, paneShown else { return }
      Task { @MainActor in panels.focusFront() }
    }
    // A switch to Tabs may hide what has the keyboard (the composer, with the file in front).
    .onChange(of: panels.arrangement) { _, arrangement in
      guard arrangement == .tabs, paneShown else { return }
      Task { @MainActor in panels.focusFront() }
    }
  }
}

/// The button that shows or hides the attached agent beside its file (103321): a file
/// shows only its viewer until it is turned on. It sits at the pane's top right: over a
/// lone file's viewer, else at the trailing end of the tab bar or the file column's header.
private struct AgentShownButton: View {
  let viewer: ViewerSession
  let shown: Bool
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var macroWindow: MacroWindow?

  static let showTitle = "Show Agent"
  static let hideTitle = "Hide Agent"

  var body: some View {
    Button {
      model.within(macroWindow) { model.toggleAgentShown(beside: viewer) }
    } label: {
      Image(systemName: "bubble.left")
    }
    .buttonStyle(.borderless)
    .help(shown ? Self.hideTitle : Self.showTitle)
    .accessibilityLabel(shown ? Self.hideTitle : Self.showTitle)
    .padding(8)
  }
}

/// A one-line strip at the top of the file pane, above the viewer: a Start's pending
/// "Starting…", its refusal, or the timeout's words (103321, designer-9).
/// It spans the whole pane, but a strip never shows while the agent is beside the file:
/// `startDone` clears it when the agent attaches, and Start is only offered with none.
private struct FileStartStrip: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.caption)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .accessibilityLabel(text)
  }
}

/// The right side: the file, with its View and Edit tabs for a file open in both. Each
/// file's view stays in the tree while another is in front, so its state is kept.
private struct FileView: View {
  let viewer: ViewerSession
  let files: [ViewerSession]
  let front: ViewerSession
  let isSelected: Bool
  /// In Tabs the agent's bar has the tabs.
  var showsBar = true
  /// The attached agent's terminal, the switch's other side; nil with no attached agent.
  var terminal: AttachedTerminal?
  // The agent's Tool Calls is a column of the item's row (153923), not a tab of the file's.
  @Environment(AppModel.self) private var model

  var body: some View {
    let showsTerminal = terminal != nil && model.primaryViewer(of: viewer).showsTerminal
    VStack(spacing: 0) {
      // Only a file open in both has tabs, or one with an attached agent (its Terminal
      // tab); one file's own header names it (design 5: one header a column).
      if showsBar && (files.count > 1 || terminal != nil) {
        FileTabBar(
          files: files, front: front.kind,
          terminal: terminal == nil ? nil : showsTerminal,
          showTerminal: { model.showAttachedTerminal(true, of: viewer) }
        ) {
          model.showAttachedTerminal(false, of: viewer)
          viewer.frontKind = $0
        }
        Divider()
      }
      ZStack {
        ForEach(files) { file in
          let shown = file === front && !showsTerminal
          fileView(file, isSelected: isSelected && shown)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
        }
      }
      .overlay(alignment: .bottom) { DiagnosticNote(viewer: front) }
      .overlay {
        if showsTerminal, let terminal { terminal }
      }
    }
  }

  @ViewBuilder private func fileView(_ file: ViewerSession, isSelected: Bool) -> some View {
    if let editor = file.editor {
      EditorPaneView(viewer: file, editor: editor, isSelected: isSelected)
    } else {
      ViewerPaneView(viewer: file, isSelected: isSelected)
    }
  }
}

/// The file's tabs over its view in Columns, for a file open in both: View and Edit. It is
/// the Tabs bar itself (`PanelTabStrip`, the Finder tabs design, step 6), which paints its
/// own opaque background, as a bar may lie over another pane.
struct FileTabBar: NSViewRepresentable {
  let files: [ViewerSession]
  let front: ViewerSession.Kind
  /// The Terminal tab, while an attached agent is beside the file (084222): whether it is
  /// in front; nil for no Terminal tab.
  var terminal: Bool? = nil
  var showTerminal: () -> Void = {}
  let select: (ViewerSession.Kind) -> Void

  /// A file session's icon, as its row and tab show it.
  static func symbol(of file: ViewerSession) -> String { PanelTabStrip.fileSymbol(of: file) }

  /// The Terminal tab's title.
  static let terminalTitle = "Terminal"

  /// The Terminal tab: the attached agent's shell in the file's place.
  static func terminalModel(isSelected: Bool, select: @escaping () -> Void)
    -> PanelTabView.Model
  {
    PanelTabView.Model(
      title: terminalTitle, symbol: "terminal", isSelected: isSelected,
      help: "The agent's terminal", accessibility: terminalTitle, progress: nil,
      popOut: nil, close: nil, select: select)
  }

  func makeNSView(context: Context) -> PanelTabStrip {
    PanelTabStrip(tabs: models)
  }

  func updateNSView(_ strip: PanelTabStrip, context: Context) {
    strip.update(tabs: models)
  }

  static func dismantleNSView(_ strip: PanelTabStrip, coordinator: ()) {
    strip.tearDown()
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelTabStrip, context: Context)
    -> CGSize?
  {
    PanelTabBar.size(for: proposal)
  }

  /// The file's tabs, read afresh (under Observation) on each change.
  private var models: PanelTabStrip.Tabs {
    let (files, front, select) = (files, front, select)
    let (terminal, showTerminal) = (terminal, showTerminal)
    return {
      var tabs = files.map { file in
        PanelTabStrip.fileModel(
          file, among: files, isSelected: terminal != true && file.kind == front,
          select: { select(file.kind) })
      }
      if let terminal {
        tabs.append(Self.terminalModel(isSelected: terminal, select: showTerminal))
      }
      return tabs
    }
  }
}

/// The attached agent's terminal in the file's place (084222's switch): its line shell (the
/// one its `$` lines run in), as a shell row shows it in the main column.
struct AttachedTerminal: View {
  let pane: ProtocolPane
  /// The agent's name, as its row shows it.
  let agent: String
  var window: WindowPanels?

  var body: some View {
    let name = pane.shells.lineShell ?? HarnessShell.firstName
    MainShellView(
      pane: pane, name: name, agent: agent, window: window,
      showInSide: {
        guard let owner = pane.agentID else { return }
        window?.onShowInSide?(ShellPlace(owner: owner, name: name))
      })
    .background(ColumnsBackground.swiftUI)
  }
}

/// A pane split in two side by side, the divider dragged and the share kept per kind
/// (`FileSessionLayout`): a file session's view and conversation (v1.104.0). When one side
/// is hidden, the other (`keepsLeft`: the left) fills the pane, keeping its place in the view tree, so it
/// isn't rebuilt as the other comes and goes. In Tabs (S9 part B) both sides are kept,
/// each at full width, and only the one in front is shown: one structure for both
/// arrangements, so a switch rebuilds neither side.
struct SessionSplitView<Left: View, Right: View>: View {
  let split: FileSessionLayout.Split
  let showsBoth: Bool
  /// The side kept when only one shows: the left (a file's view, a folder session's
  /// conversation), else the right.
  let keepsLeft: Bool
  /// There is a left side at all: a file with no agent shown has only its view (103321).
  var hasLeft = true
  var arrangement = PanelArrangement.columns
  /// In Tabs, which side is in front (`PanelFront.visible`); neither while one of the
  /// window's slots is.
  var tabsShow: (conversation: Bool, right: Bool) = (true, true)
  let help: String
  let label: String
  @ViewBuilder let left: () -> Left
  @ViewBuilder let right: () -> Right
  @State private var layout = FileSessionLayout.shared
  /// The share being dragged to, before it's kept.
  @State private var dragging: Double?
  /// The left side's width drawn when the press on the divider began.
  @State private var dragStart: CGFloat?
  @Environment(\.paneShown) private var paneShown

  static var dividerWidth: CGFloat { PanelDivider.width }
  static var space: String { "sessionSplit" }

  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let tabs = arrangement == .tabs
      let both = showsBoth && hasLeft && !tabs
      let leftWidth =
        both
        ? FileSessionLayout.viewWidth(
          fraction: dragging ?? layout.fraction(split), in: width, divider: Self.dividerWidth)
        : width
      let leftShown = !tabs || tabsShow.conversation
      let rightShown = !tabs || tabsShow.right
      // A ZStack, not an HStack, so Tabs can lay the sides over each other; each child's
      // condition holds across a switch, so neither is rebuilt.
      ZStack(alignment: .topLeading) {
        if hasLeft && (tabs || showsBoth || keepsLeft) {
          left()
            .frame(width: leftWidth)
            .frame(maxHeight: .infinity)
            .environment(\.paneShown, paneShown && leftShown)
            .panelShown(leftShown)
        }
        if both {
          divider(width: width, leftWidth: leftWidth)
            .padding(.leading, leftWidth)
            .zIndex(1)
        }
        if tabs || showsBoth || !keepsLeft {
          right()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.leading, both ? leftWidth + Self.dividerWidth : 0)
            .panelShown(rightShown)
        }
      }
      .frame(width: width, height: geometry.size.height, alignment: .topLeading)
      .coordinateSpace(.named(Self.space))
    }
    // Opaque everywhere it covers: a file session's pane lies over the deck of terminals
    // (`DetailView`), so the divider's gap and the tab strip (both clear) showed the
    // terminal behind (the human, 16 Nov).
    .background(ColumnsBackground.swiftUI)
  }

  /// The thin line between the sides, in a gap that is all grab zone (085332, 043519),
  /// `leftWidth` the left side's width now.
  private func divider(width: CGFloat, leftWidth: CGFloat) -> some View {
    PanelDividerGrab(
      width: Self.dividerWidth,
      onDrag: { distance in
        let start = dragStart ?? leftWidth
        if dragStart == nil { dragStart = start }
        dragging = FileSessionLayout.fraction(
          dragTo: start + distance + Self.dividerWidth / 2, in: width, divider: Self.dividerWidth)
      },
      onEnd: {
        if let dragging { layout.setFraction(dragging, for: split) }
        dragging = nil
        dragStart = nil
      }
    )
    .help(help)
    .accessibilityLabel(label)
  }
}

/// The harness's last word about the session, quietly over the bottom of the view, gone
/// after a while.
private struct DiagnosticNote: View {
  let viewer: ViewerSession
  /// The `diagnosticShownUntil` that has passed. Nothing ticks while there is no note:
  /// a task sleeps until the note's end, and only then is the view drawn again.
  @State private var expired: Date?

  var body: some View {
    Group {
      if let text = viewer.diagnostic, let until = viewer.diagnosticShownUntil,
        expired != until, until > .now
      {
        Text(text)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(3)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(.regularMaterial, in: .rect(cornerRadius: 8))
          .padding(10)
          .transition(.opacity)
          .help(text)
      }
    }
    .task(id: viewer.diagnosticShownUntil) {
      guard let until = viewer.diagnosticShownUntil else { return }
      let wait = until.timeIntervalSinceNow
      if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
      if !Task.isCancelled { withAnimation { expired = until } }
    }
  }
}
