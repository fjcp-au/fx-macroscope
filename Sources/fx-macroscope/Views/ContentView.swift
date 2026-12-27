import MacroHarness
import MacsSharedSwiftUI
import SwiftUI
import MacsModel
import MacsSharedCore

/// The main window's detail item (columns 2+), with the window's alerts; the navigation
/// column is the split view controller's sidebar item beside it (`MainSplitViewController`,
/// macs-3), and the sheets are AppKit's (`ModelSheets`, macs-7).
struct ContentView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  var body: some View {
    DetailView()
    .alert(item: alertBinding) { alert in
      if let retry = alert.detachesFirst {
        return Alert(
          title: Text(alert.title), message: Text(alert.message),
          primaryButton: .default(Text("Detach It and Attach")) { [model, window] in
            model.within(window) { model.detachThenAttach(retry) }
          },
          secondaryButton: .cancel())
      }
      guard let place = alert.opensSession else {
        return Alert(title: Text(alert.title), message: Text(alert.message))
      }
      return Alert(
        title: Text(alert.title), message: Text(alert.message),
        primaryButton: .default(Text("Open Its Agent")) { [model, window] in
          model.within(window) { model.openFileSession(place) }
        },
        secondaryButton: .cancel(Text("OK")))
    }
  }

  /// The model's alert, up only in the window that asked for it (`showsSheets(in:)`).
  private var alertBinding: Binding<AppAlert?> {
    Binding(
      get: { [model, window] in model.showsSheets(in: window) ? model.alert : nil },
      set: { [model, window] alert in model.within(window) { model.alert = alert } })
  }
}

/// The detail column: the side panel, then the window's column strip (macs-25) when it has
/// columns. The reader and the stack stay whatever the strip holds, so the side panel is
/// never rebuilt; it is a view of its own, so a live resize redraws only the strip's width.
private struct DetailView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  var body: some View { model.within(window) { content } }

  private var content: some View {
    // The reader's closure runs at layout, outside `body`'s `within`: it sets the window again.
    GeometryReader { proxy in
      model.within(window) { detail(size: proxy.size) }
    }
    // Clear of the list's divider's grab zone (item 043519): a text view or terminal under
    // it put its own pointer there, so the divider seemed to grab on the list's side only.
    .padding(.leading, PanelDivider.grab)
    .background(ColumnsBackground.swiftUI)
  }

  /// The side panel, the whole detail: the selected item's row draws every column, another
  /// item's included (153923; the strip beside it is gone).
  @ViewBuilder private func detail(size: CGSize) -> some View {
    SidePanelView()
      .frame(width: size.width, height: size.height, alignment: .topLeading)
  }
}

/// The side panel: the selected item's row of columns (153923), the selected session's pane
/// (or the selected viewer, or the Macromail pane) in its conversation's column.
private struct SidePanelView: View {
  @Environment(AppModel.self) private var model
  @Environment(WindowManager.self) private var manager
  @Environment(MacroWindow.self) private var window: MacroWindow?

  var body: some View { model.within(window) { sidePanel } }

  /// An agent is shown in one window at a time (085219): while another window shows the
  /// selected one, this window's whole panel is a placeholder, not its row, with a button
  /// that brings that window forward.
  ///
  /// A window that has closed draws nothing. Its views would read the active window
  /// (`within`), so its deck would take back the agent's one view from the window left
  /// (085219).
  @ViewBuilder private var sidePanel: some View {
    if let window, !model.macroWindows.contains(where: { $0 === window }) {
      Color.clear
    } else if let session = model.store.selectedSession, model.showsAgentPlaceholder {
      ContentUnavailableView {
        Label(SessionRowPresentation(session).title, systemImage: "macwindow.on.rectangle")
      } description: {
        Text("This agent is open in another window.")
      } actions: {
        Button("Show Window") { model.within(window) { model.revealSelection() } }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(ColumnsBackground.swiftUI)
    } else {
      rowPanel
    }
  }

  @ViewBuilder private var rowPanel: some View {
    ItemRowView {
      // The row runs this in a reader at layout, outside `body`'s `within`: without the
      // window set again, a second window's deck showed the active window's selection and
      // took that window's view of the agent, back and forth (002410).
      model.within(window) { main }
    }
      // The banners (the quit wait, the update) are AppKit's, over columns 1 onward
      // (`MainSplitViewController.placeBanners`, item 044500), which insets the columns'
      // safe area by the banners' height.
  }

  /// The deck stays mounted whatever is selected, so its panes are never re-embedded;
  /// a placeholder covers it when there's nothing to show.
  private var main: some View {
    // A session another window shows has its pane there (macs-20): the placeholder here.
    let selected = model.selectedDeckPane
    let window = model.macroWindow
    return ZStack {
      PaneDeckView(
        panes: model.deckPanes, selected: model.deckSelection, windowPanels: window.panels,
        windowID: window.id)
      if window.isMacromailSelected {
        MacromailPaneView()
      } else if window.isAuditSelected {
        AuditPaneView()
      } else if window.isResumingSelected {
        ResumingPaneView()
      } else if window.isPacerSelected {
        PacerPaneView()
      } else if window.isProvidersSelected {
        ProvidersPaneView()
      } else if window.isMcpServersSelected {
        McpServersPaneView()
      } else if window.isLocationSelected {
        LocationPaneView()
      } else if window.isDefaultProviderSelected {
        DefaultProviderPaneView()
      } else if selected == nil {
        placeholder
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(ColumnsBackground.swiftUI)
      }
      // Every open viewer stays mounted, the selected one on top: its zoom, scroll
      // position and page survive a change of row.
      // A file open as a viewer and as an editor is one row, and its tabs View and Edit;
      // no Edit tab while the editor has a column (one editor per file, macs-29).
      ForEach(model.rowViewers) { viewer in
        // A `ForEach`'s content may run later than this body: it sets the window again.
        let (shown, files) = model.within(window) {
          (model.isRowViewerShown(viewer.id), model.sidePanelFiles(of: viewer))
        }
        FileSessionPaneView(
          viewer: viewer, files: files, isSelected: shown,
          window: window.panels)
          .environment(\.paneShown, shown)
          .opacity(shown ? 1 : 0)
          .allowsHitTesting(shown)
          .accessibilityHidden(!shown)
      }
      // An orphaned file conversation's transcript: readable, not startable.
      if let orphan = window.selectedOrphan {
        OrphanPaneView(orphan: orphan, pane: model.orphanPane(orphan))
      }
      // The selection shown in a column of the strip (macs-25): it is drawn there, once.
      if let column = model.sidePanelColumn {
        ContentUnavailableView {
          Label(
            RowColumnLook.title(of: model.columnContent(column.item)), systemImage: ColumnStripLook.symbol)
        } description: {
          Text("This item is shown in a column.")
        } actions: {
          Button("Show Column") { here { model.macroWindow.bringColumnForward(column.id) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ColumnsBackground.swiftUI)
      }
    }
    // The model's questions, each up only in the window that asked (`showsSheets(in:)`).
    .confirmationDialog(
      relinkTitle, isPresented: relinkBinding, titleVisibility: .visible,
      presenting: model.relinkQuestion
    ) { _ in
      Button("Keep the Relinked Agent") { here { model.answerRelink(keepingOrphan: true) } }
      Button("Keep the File's Own") { here { model.answerRelink(keepingOrphan: false) } }
      Button("Cancel", role: .cancel) { here { model.answerRelink(keepingOrphan: false) } }
    } message: { question in
      Text("“\(question.path)” has an agent already. Which should the file keep? The other one is left orphaned.")
    }
    .confirmationDialog(
      model.deleteQuestion?.headline ?? "Move the agent to the Bin?",
      isPresented: shown(model.deleteQuestion != nil) { model.deleteQuestion = nil },
      titleVisibility: .visible, presenting: model.deleteQuestion
    ) { _ in
      Button("Move to Bin", role: .destructive) { here { model.answerDelete(confirmed: true) } }
      Button("Cancel", role: .cancel) { here { model.answerDelete(confirmed: false) } }
    } message: { question in
      Text(question.message)
    }
    .confirmationDialog(
      closingQuestion, isPresented: closingBinding, titleVisibility: .visible,
      presenting: model.closingEditorID
    ) { id in
      Button("Keep Mine and Close") { here { model.finishClosingEditor(id, with: .yours) } }
      Button("Take Disk's and Close") { here { model.finishClosingEditor(id, with: .disk) } }
      Button("Cancel", role: .cancel) { here { model.finishClosingEditor(id, with: nil) } }
    } message: { _ in
      Text("The file changed on disk while your edits waited. Close with which text?")
    }
  }

  /// Runs an action within this view's window.
  private func here(_ action: () -> Void) { model.within(window, action) }

  /// A dialog's binding: up while `asked` holds and this window owns the model's
  /// questions; dismissing it runs `dismiss` within the window.
  private func shown(
    _ asked: @autoclosure @escaping () -> Bool, dismiss: @escaping () -> Void
  ) -> Binding<Bool> {
    Binding(
      get: { [model, window] in model.within(window) { asked() && model.showsSheets(in: window) } },
      set: { [model, window] isShown in if !isShown { model.within(window, dismiss) } })
  }

  private var relinkBinding: Binding<Bool> {
    shown(model.relinkQuestion != nil) { model.relinkQuestion = nil }
  }

  private var relinkTitle: String {
    "Relink “\(model.relinkQuestion?.orphan.name ?? "the agent")”?"
  }

  /// An editor's ✕ with a merge waiting asks first (`closingEditorID`).
  private var closingBinding: Binding<Bool> {
    shown(model.closingEditorID != nil) { model.closingEditorID = nil }
  }

  private var closingQuestion: String {
    let name = model.closingEditorID.flatMap { model.viewer($0) }?.name ?? "the file"
    return "Close \(name) with a merge waiting?"
  }

  @ViewBuilder private var placeholder: some View {
    if !model.hasMacroSpace {
      ContentUnavailableView {
        Label("No Macrospace Open", systemImage: "folder.badge.plus")
      } description: {
        Text("Open a folder holding .macrospace/config.toml: its microspaces and their agents fill the navigation column. A microspace outside every macrospace opens in the “\(AnonymousMacroSpace.name)” window.")
      } actions: {
        // No shortcut of its own: File › Open Macrospace or Microspace… holds ⌘O.
        Button("Open…") { manager.openPanel() }
        Button("New Macrospace…") { manager.newMacroSpacePanel() }
      }
    } else if case .file(let file, _)? = model.macroWindow.pendingPlace {
      // A restored window's file, waiting for the harness to offer viewers (item 133304):
      // its name and a quiet "Opening", never "No Agent Selected".
      ContentUnavailableView {
        Label((file.path as NSString).lastPathComponent, systemImage: "doc")
      } description: {
        Text("Opening…")
      }
    } else if let key = model.selectedReminderKey {
      // A reminder row: its prompt, read-only, with Cancel Reminder while the harness takes
      // it; a line saying so once it has gone.
      ReminderDetailView(
        prompt: model.selectedReminder,
        state: model.reminderState(key: key),
        cancel: model.canCancelReminder(key: key) ? { model.cancelReminder(key: key) } : nil,
        switchTo: model.canSwitchReminder(key: key)
          ? { on in model.switchReminder(key: key, on: on) } : nil)
    } else if let row = model.selectedPlaceholder {
      // A macrospace, microspace, folder, Notes or file row (tour finding 75, 004233): its
      // symbol, its name and a line saying what it is; a link with no original here, Show in
      // Finder on the link (macs-22).
      ContentUnavailableView {
        Label(row.name, systemImage: row.symbol)
      } description: {
        Text(row.caption)
      } actions: {
        if let url = row.finderURL {
          Button(RevealItems.showInFinderTitle) { AppModel.revealInFinder(url) }
        }
      }
    } else if let scope = model.macroWindow.selectedServicesGroup {
      // A Services group (the services groups design): its stack in its roll-up's look,
      // and the services it lists now.
      let symbol = model.servicesSymbol(scope)
      ContentUnavailableView {
        Label {
          Text(ServicesGroupID.title(scope))
        } icon: {
          Image(systemName: symbol.name)
            .foregroundStyle(symbol.color.map { Color(nsColor: $0) } ?? Color.primary)
        }
      } description: {
        Text(model.servicesLine(scope))
      }
    } else if let session = model.store.selectedSession, session.state == .inactive {
      InactiveConversationView(session: session)
    } else if model.store.microspaces.isEmpty, model.anonymous != nil {
      ContentUnavailableView {
        Label("No Microspaces", systemImage: "folder")
      } description: {
        Text("Microspaces opened from outside every macrospace gather here. Open one with File › \(FileMenuOwner.openTitle) (⌘O).")
      }
    } else if model.store.microspaces.isEmpty {
      ContentUnavailableView {
        Label("No Microspaces", systemImage: "folder")
      } description: {
        Text("No folder in this macrospace holds \(MicroSpaceValidator.markerList). Add one, then Refresh Macrospace (⌘R).")
      }
    } else {
      ContentUnavailableView {
        Label("No Agent Selected", systemImage: "terminal")
      } description: {
        Text("Pick an agent in the navigation column, or start a new one with ⌘T.")
      }
    }
  }
}

/// An orphaned file conversation (v1.104.0): its history, read from its files, with a
/// note where the composer's field would take a message, Look Again, the files the harness
/// found that look like it (re-pairing, step 4), and Relink to File…. A lost package agent's
/// pane says it is lost and offers Attach… and Detach instead (macs-15).
private struct OrphanPaneView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let orphan: FileOrphan
  let pane: ProtocolPane

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: FileConversationMark.orphanSymbol(orphan))
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 1) {
          Text(orphan.title).font(.headline)
          Text(
            orphan.package == nil
              ? "Was \(orphan.path). \(RepairWords.orphan(candidates: model.candidates(of: orphan).count))"
              : "Was \(orphan.path). \(AgentPackageNotice.lost.message)")
            .font(.caption)
            .foregroundStyle(.secondary)
          if let note = model.repairNote(of: orphan.conversation) {
            Text(note)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        Spacer()
        if model.isRepairing(orphan.conversation) { RunningIndicatorView(size: 13).inProgressLabel() }
        if orphan.package == nil {
          Button("Look Again") { here { model.lookAgain(orphan) } }
            .disabled(model.isRepairing(orphan.conversation))
          OrphanCandidatesMenu(orphan: orphan)
          Button("Relink to File…") { here { model.chooseRelinkTarget(for: orphan) } }
          Button("Move Agent to Bin…") { here { model.askDeleteOrphan(orphan) } }
        } else {
          // A lost agent (macs-15): Attach… to the file it is about now, or Detach to keep it
          // as a folder agent; Detach greyed out on a harness without `attach-agent`.
          Button("Attach…") { here { model.chooseRelinkTarget(for: orphan) } }
          Button("Detach") { here { model.detach(orphan) } }
            .disabled(!model.offersAttach)
            .help(model.offersAttach ? "" : AppModel.needsAttachHarnessNote)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      Divider()
      AgentPaneBody(pane: pane)
    }
    .background(ColumnsBackground.swiftUI)
  }

  /// Runs an action within this view's window: a question it asks comes up there.
  private func here(_ action: () -> Void) { model.within(window, action) }
}

/// A conversation on disk with no session here: Start runs MICA on it (Return), unless
/// another app holds its lock. The shared `StartBox`, with the folder's repairs.
private struct InactiveConversationView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let session: Session

  /// Runs an action within this view's window.
  private func here(_ action: () -> Void) { model.within(window, action) }

  var body: some View {
    StartBox(
      title: SessionRowPresentation(session).title,
      systemImage: session.activeElsewhere ? "lock.circle" : "circle",
      start: { here { _ = model.startConversation(session.id) } },
      startEnabled: !session.activeElsewhere,
      returnStarts: true
    ) {
      if session.activeElsewhere {
        Text("This agent is active in another app. Stop it there to resume it here.")
      } else {
        Text(StartBoxWords.lastActive(session.lastActiveOnDisk))
      }
      // What it will start with (054643), dimmed: it has no composer to show it under.
      if !session.activeElsewhere, let line = TranscriptStatus.startsWith(session.startsWith) {
        Text(line).foregroundStyle(.tertiary)
      }
      if let proposal = model.proposal(of: session) {
        Text(RepairWords.proposal(path: proposal))
      } else if model.folderIsMissing(session) {
        Text(RepairWords.folderMissing(workdir: session.workdir))
      }
      if let conversation = session.savedConversation, let note = model.repairNote(of: conversation) {
        Text(note)
      }
      // A copy won't start, and its pane has no button for it (the menus redesign, macs-14).
      if session.packageNotice == .copy {
        Text(AppModel.copyNote)
      }
    } actions: {
      if model.proposal(of: session) != nil {
        Button("Use This Folder") { here { model.useProposal(of: session) } }
        Button("Not Now") { here { model.dismissProposal(of: session) } }
      }
      if model.folderIsMissing(session) {
        Button("Look Again") { here { model.lookAgain(session) } }
          .disabled(session.savedConversation.map(model.isRepairing) ?? true)
      }
    }
  }
}

/// The files the harness found that look like an orphan's: choosing one relinks the agent
/// to it. Absent when there are none.
struct OrphanCandidatesMenu: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let orphan: FileOrphan

  var body: some View {
    let candidates = model.candidates(of: orphan)
    if !candidates.isEmpty {
      Menu("Looks Like…") {
        ForEach(candidates, id: \.self) { path in
          Button(path) { model.within(window) { model.relink(orphan, toCandidate: path) } }
        }
      }
      .fixedSize()
    }
  }
}

