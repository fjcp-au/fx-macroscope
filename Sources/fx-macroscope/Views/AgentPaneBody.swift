import AppKit
import MacroHarness
import MacsShared
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI
import UniformTypeIdentifiers
import MacsModel
import MacsTerminal

/// A protocol session's bottom bar, under its transcript (`AgentPaneBodyView`, AppKit 3):
/// whatever MICA is waiting for, the composer at its prompt or a card for an approval or a
/// question. Still SwiftUI, hosted in an island of its own; it measures its own height for
/// the AppKit body to lay it out (`AgentPaneBodyState.barHeight`). It also reads the
/// sidebar's icon size for the transcript's working cog (`AgentPaneBodyState.rowSize`):
/// on macOS the environment's `sidebarRowSize` follows System Settings, outside a list too.
struct AgentPaneBottomBar: View {
  let pane: ProtocolPane
  let state: AgentPaneBodyState
  @Environment(\.sidebarRowSize) private var rowSize

  private var transcript: MicaTranscript { pane.transcript }

  var body: some View {
    // The one transcript style (scopekit's `TranscriptStyle`), set once above everything
    // the pane draws in SwiftUI: its cards and the composer below the rows.
    bottomBar
      // The approval card sets its own insets, from the mockup (`ApprovalCardMetrics`).
      .padding(isApproval ? 0 : 12)
      .frame(maxWidth: .infinity)
      .background(agentTint)
      .background(.bar)
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
        if state.barHeight != height { state.barHeight = height }
      }
      .onChange(of: rowSize, initial: true) {
        if state.rowSize != rowSize { state.rowSize = rowSize }
      }
      .frame(maxHeight: .infinity, alignment: .top)
      .macTranscriptStyle()
      .environment(\.paneShown, state.shown)
  }

  private var paneHeight: CGFloat { state.paneHeight }

  private var isApproval: Bool {
    if case .approve = transcript.gate { true } else { false }
  }

  /// The agent's own background colour behind the bar (item 073538): clear without one.
  private var agentTint: Color {
    pane.agentColor?().map { Color(nsColor: AgentColorLook.background($0)) } ?? .clear
  }

  @ViewBuilder private var bottomBar: some View {
    switch transcript.gate {
    case .approve(let command, _):
      ApprovalCard(command: command, pane: pane)
    case .reply(let request):
      QuestionCard(
        request: request, pane: pane, maxQuestionHeight: QuestionCap.cap(paneHeight: paneHeight))
    // A shell gate is MACS running a `$` line: the composer stays, with Stop showing
    // (`isWorking`), and the run's own row is in the transcript above.
    case .shell, .prompt, nil:
      Composer(pane: pane)
    }
  }
}

extension EnvironmentValues {
  /// False for a pane that is not on screen: a file session's row hidden with `.opacity(0)`
  /// (which scopekit's ring can't see), and a session the deck hides with `isHidden`
  /// (`FolderPaneView`). The transcript is not drawn there, and the composer's footer draws
  /// its cache ring once, with no timeline.
  @Entry var paneShown = true
}

/// The composer's chain: what the agent runs on; nil when there is none of it. The context
/// and the cache are the status block's own parts (`ComposerStatusView`), not words here.
///
/// The chain (163713; in this order since 051920; as a chain since 142724; the label and the
/// account in brackets since 085024) is the provider, then tier and model, joined by
/// scopekit's `StatusChain.text`: `claude-code (anthropic2)  ›  large (opus-5-5)`.
/// - **The provider:** its label, lower case, as the human asked (085024); not the display name,
///   which the menus and the providers list keep
/// - **The account,** in brackets after it, only for Claude Code, by its label
///   (`claude-code…`): the name only, never an email or a token (acct-macs-1), as
///   `ClaudeAccounts.shown` reads it
/// - **The tier** as MICA sends it (model tiers, `docs/2026-11-27-model-tiers-design.md`),
///   then the model in brackets (`StatusChain.tierAndModel`)
/// - **The model** as the config names it, lowercase, with `claude-` dropped
///   (`StatusChain.modelName`: `opus-5-5`); else the model in a label of the `/` form
///   (`claude-code/opus`, item 104006)
///
/// The whole label is in the chain's tooltip too (`labelHelp`). Every part is shown as it
/// comes: scopekit's decoder has cleaned it (`UntrustedText.display`), so nothing here cleans
/// or escapes it again. isos's `HarnessAgentScreen.trail` is its twin.
enum TranscriptStatus {
  /// Label (account) › tier (model), the account only for Claude Code; nil when there is none
  /// of them. A label with a model in it (`claude-code/opus`, as a tier-run agent's comes) is
  /// split at its first `/`: the model is shown when MICA sent none.
  static func trail(
    provider: String?, account: String?, tier: String?, model: String? = nil
  ) -> String? {
    StatusChain.text(
      [
        providerText(provider: provider, account: account),
        tierModelText(provider: provider, tier: tier, model: model),
      ].compactMap(\.self))
  }

  /// The provider part of the trail: the label in lower case, and the account in brackets
  /// for Claude Code only; nil when there is no label. The sidebar's Provider column shows
  /// the same text (110823).
  static func providerText(provider: String?, account: String?) -> String? {
    let provider = splitProvider(provider).provider
    // Claude Code by its label's family (`claude-code`, `claude-code-*`, `claude-code/…`);
    // isos's twin keys on the label too (051920 review, N1).
    let isClaudeCode = provider.map { ProviderDisplayName.of($0) == ProviderDisplayName.claudeCode } == true
    let shownAccount =
      isClaudeCode ? account.flatMap { $0.isEmpty ? nil : MacsModel.ClaudeAccounts.shown($0) } : nil
    return provider.flatMap { label -> String? in
      guard !label.isEmpty else { return nil }
      let lower = label.lowercased()
      return shownAccount.map { "\(lower) (\($0))" } ?? lower
    }
  }

  /// The tier-and-model part of the trail, `large (opus-5-5)`: the model is the label's own
  /// (`claude-code/opus`) when MICA sent none. The sidebar's Model column shows the same
  /// text (110823).
  static func tierModelText(provider: String?, tier: String?, model: String?) -> String? {
    StatusChain.tierAndModel(
      tier: tier, model: StatusChain.modelName(model) ?? StatusChain.modelName(splitProvider(provider).model))
  }

  /// The chain's tooltip: the provider's label, as MICA names it (`claude-code-opus`); nil
  /// without one.
  static func labelHelp(_ label: String?) -> String? {
    guard let label, !label.isEmpty else { return nil }
    return "Provider label: " + label
  }

  /// `claude-code/opus` → (`claude-code`, `opus`); a label with no `/` as it is, no model.
  static func splitProvider(_ label: String?) -> (provider: String?, model: String?) {
    guard let label, let slash = label.firstIndex(of: "/") else { return (label, nil) }
    let model = String(label[label.index(after: slash)...])
    return (String(label[..<slash]), model.isEmpty ? nil : model)
  }

  /// The dimmed line of an agent that isn't running (054643): what it will start with, in
  /// the live chain's words: `Starts on claude-code (anthropic1)  ›  large (opus)`. No context
  /// and no cache: there are none until it runs. Nil when the harness sent nothing it can
  /// say (an older harness, an orphan, a broken config).
  static func startsWith(_ startsWith: HarnessStartsWith?) -> String? {
    guard let startsWith, !startsWith.isEmpty,
      let trail = trail(
        provider: startsWith.provider, account: startsWith.account, tier: startsWith.tier,
        model: startsWith.model)
    else { return nil }
    return "Starts on " + trail
  }

  /// The composer's line: while the file's agent sleeps, or while MICA hasn't spoken yet
  /// (mid-start: no `hello`, no `provider-changed`). Once awake it goes, even from a MICA
  /// that never sends `provider-changed` (macs-9 review, F2).
  static func startsWith(
    _ startsWith: HarnessStartsWith?, asleep: Bool, provider: String?, micaVersion: String?
  ) -> String? {
    guard asleep || (provider == nil && micaVersion == nil) else { return nil }
    return self.startsWith(startsWith)
  }
}

/// Copy for a card's text (the approval's command and details, the question): the cards'
/// text is not selectable either, so a right-click on it copies it whole.
private struct CopyCardText: ViewModifier {
  let text: String

  func body(content: Content) -> some View {
    content.contextMenu {
      Button("Copy") { TranscriptCopyCoordinator.putOnPasteboard(text) }
    }
  }
}

// MARK: The bottom bar

/// The interrupt button's look: an orange stop sign, the one it had before 15 Nov.
/// It was a raised hand for a while, so it wouldn't be taken for stopping dictation;
/// the microphone pulses while it listens now, so the stop sign is back (28 Nov).
enum InterruptButton {
  static let symbol = "stop.circle.fill"
  static let tint = Color.orange
  /// Command-period alone (061834): `.cancelAction` is Escape too, and Escape is for other
  /// things. An approval's Deny and a choice card's cancel take it too. In the app the menu
  /// bar sees ⌘. first: Agent › Stop the Turn does the same (`ProtocolPane.stopTheTurn`).
  static let shortcut = KeyboardShortcut(".", modifiers: .command)
  static let help = "Interrupt (⌘.)"
}

extension View {
  /// The composer field's look: plain, body size, one to ten lines, padded on a tinted
  /// card. Proportional, on the submission tint: the field previews the card the
  /// message becomes (what you type is what you'll see). The wash is state-driven
  /// (the human): focused wears the active-tab blue at a third strength (the full blue read
  /// as intense on relaunch); unfocused keeps the quaternary grey, an
  /// inactive-but-selected tab. The transcript's cards stay quiet: they are history,
  /// not something about to be acted on.
  func composerField(focused: Bool) -> some View {
    textFieldStyle(.plain)
      .font(.body)
      .lineLimit(1...10)
      .composerCard(focused: focused)
  }

  /// The composer's card alone: the padding and the tinted wash (`composerField` without
  /// the `TextField` styling, for `ComposerTextView`). Red while the agent runs on the
  /// emergency provider (em-macs-1), as on the phone.
  func composerCard(focused: Bool, emergency: Bool = false) -> some View {
    padding(.horizontal, ComposerRow<EmptyView, EmptyView>.fieldInsets.leading)
      .padding(.vertical, ComposerRow<EmptyView, EmptyView>.fieldInsets.top)
      .background(
        emergency
          ? AnyShapeStyle(Color.red.opacity(focused ? 0.18 : 0.1))
          : focused ? AnyShapeStyle(Color.humanInput) : AnyShapeStyle(.quaternary),
        in: .rect(cornerRadius: 8)
      )
  }
}

/// The field with its buttons beside it. The buttons sit in a slot as tall as a
/// one-line field, each centred in it, and the slot is bottom-aligned with the field:
/// a one-line field and its buttons share a centre, and a taller one keeps them level
/// with its last line, as in Messages (the human, 16 Nov: the icons were off-centre).
struct ComposerRow<Field: View, Trailing: View>: View {
  /// The field's padding inside its card.
  static var fieldInsets: EdgeInsets { EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10) }

  let field: Field
  let trailing: Trailing

  init(@ViewBuilder field: () -> Field, @ViewBuilder trailing: () -> Trailing) {
    self.field = field()
    self.trailing = trailing()
  }

  var body: some View {
    HStack(alignment: .bottom, spacing: 8) {
      field
      ZStack {
        // Sizes the slot: a line of body text with the field's own vertical padding.
        Text("X")
          .font(.body)
          .padding(.vertical, Self.fieldInsets.top)
          .frame(width: 0)
          .hidden()
        trailing
      }
    }
  }
}

/// The message field: Return sends at MICA's prompt, ⌥Return adds a line. While MICA
/// works, Interrupt (⌘., never Esc: 061834) interrupts it.
private struct Composer: View {
  let pane: ProtocolPane
  @State private var text = ""
  /// Images pasted since the last send: their `paste-…` names (the files sit in
  /// the microspace's `tmp/pasted/`).
  @State private var attachments: [String] = []
  /// Whether the field holds the keyboard (its text view says so: `ComposerTextView`).
  @State private var focused = false
  /// Bumped to give the field the keyboard (`takeFocus`).
  @State private var focusTake = 0
  /// Where the composer is, so it takes the keyboard of its own accord only as
  /// `ComposerFocus` allows.
  @State private var focusAnchor = FocusAnchor()
  /// Watches for bare ↑/↓ while this field holds focus (shell-style history walking;
  /// installed in onAppear, removed in onDisappear). Local to the composer, so other
  /// surfaces — the transcript's selection, another session's field — are untouched.
  @State private var arrowMonitor: Any?
  /// Whether the pane is on screen: a hidden pane's footer drops its one-second countdown
  /// (a `TimelineView` tick is a hosting-view update, which invalidates the whole window's
  /// layout, hidden pane or not).
  @Environment(\.paneShown) private var paneShown

  private var transcript: MicaTranscript { pane.transcript }
  /// At MICA's prompt, or a file session's agent asleep (its first message wakes it).
  private var atPrompt: Bool { transcript.gate == .prompt || transcript.isAsleep }

  /// The focus whose chip the human dismissed (its ✕): left out of the messages he writes
  /// until he focuses an editor or viewer again (`EditorFocus.generation`).
  @State private var dismissedFocus: Int?

  /// The attached file's chip and its ✕ (084231, macs-7): the context left out until the
  /// selection or the text moves on.
  @State private var fileChip = FileAgentChip()

  /// Copy All's "Copied", for 1.2 s after a copy (in Text).
  @State private var copiedFlash = false

  /// What the editor chip shows and the message sends (v1.103.0): the microspace's
  /// focused editor or viewer, for a MICA that reads it, unless dismissed. An attached
  /// agent's is its file's editor while it is shown (084231, 103935), on every message
  /// whatever the setting, unless its chip's ✕ left it out: one context, never both.
  private var editorContext: EditorContext? {
    MessageContext.choose(own: ownContext, shown: { fileChip.shown($0) }) {
      guard pane.sendsEditorContext(), transcript.readsEditorContext,
        let focus = pane.editorFocus, focus.generation != dismissedFocus
      else { return nil }
      return focus.context
    }
  }

  /// The attached file's context, before its chip's ✕; nil with no attached file, or its
  /// editor hidden.
  private var ownContext: EditorContext? { pane.ownFileContext?() }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let editorContext {
        if ownContext != nil { fileAgentChip(editorContext) } else { editorChip(editorContext) }
      }
      if !attachments.isEmpty { attachmentChips }
      if !transcript.queuedMessages.isEmpty { queueChips }
      if !pane.harnessQueue.lines.isEmpty { harnessQueueChips }
      if !pane.transcript.queuedSends.isEmpty { sendingChips }
      ComposerRow {
        // Grows to ten lines, then scrolls (M1: `ComposerTextView`).
        ComposerTextView(
          text: $text, focused: $focused, focusRequest: focusTake, placeholder: placeholder,
          slashUI: transcript.helloUI, onSubmit: { send() },
          // ⌥Return while a queued message can take more: queue this one as new.
          optionReturn: {
            guard !atPrompt, pane.appendTarget != nil else { return false }
            send(asNew: true)
            return true
          }
        )
        .composerPlaceholder(placeholder, shown: text.isEmpty)
        .disabled(!transcript.isRunning)
        .composerCard(focused: focused, emergency: transcript.emergency)
      } trailing: {
        if transcript.isWorking {
          Button("Interrupt", systemImage: InterruptButton.symbol) { pane.interrupt() }
            .foregroundStyle(InterruptButton.tint)
            .keyboardShortcut(InterruptButton.shortcut)
            .help(InterruptButton.help)
        } else {
          Button("Send", systemImage: "arrow.up.circle.fill") { send() }
            .disabled((!atPrompt && !transcript.isRunning) || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
        }
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.borderless)
      // While MICA works and a queued message can take more (scopekit's
      // `QueuedEntries.lastAppendable`), Return adds to it and ⌥Return queues a new one.
      if !atPrompt, pane.appendTarget != nil {
        Text("Adds to the queued message · ⌥↩ New message")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      // In Text, Copy All. Rendered or Text is View › Conversation's (⌥⌘1, ⌥⌘2); the
      // composer's segmented control for it went in macs-5.
      if pane.transcriptView.mode == .text {
        HStack(spacing: 10) {
          Button {
            if TranscriptCopyCoordinator.putOnPasteboard(pane.transcriptText) {
              copiedFlash = true
              Task {
                try? await Task.sleep(for: .seconds(1.2))
                copiedFlash = false
              }
            }
          } label: {
            Label(copiedFlash ? "Copied" : "Copy All", systemImage: "doc.on.doc")
              .font(.caption)
          }
          .buttonStyle(.borderless)
          .help("Copy the loaded rows")
          .disabled(transcript.entries.isEmpty)
          Spacer()
        }
      }
      ComposerFooterNotes(
        chain: chain, contextPercent: transcript.contextPercent,
        contextEstimate: transcript.contextIsEstimate, cacheExpiresAt: transcript.cacheExpiresAt,
        paneShown: paneShown, pasteNote: pasteNote, pasteStatus: pasteStatus,
        startsOn: startsOn, statusHelp: statusHelp)
    }
    .background(ComposerFocusAnchor(anchor: focusAnchor))
    // Each of these takes the keyboard only as `ComposerFocus` allows: never from the
    // navigator, another field or another window (backlog 20261121074658).
    .onAppear {
      text = pane.draft
      copiedFlash = false
      focusAnchor.onAppear { takeFocus() }
      installArrowMonitor()
    }
    .onDisappear { if let arrowMonitor { NSEvent.removeMonitor(arrowMonitor) } }
    .onChange(of: text) { pane.draft = text }
    // The cursor moved, the selection changed or the text was edited: the chip comes back.
    .onChange(of: ownContext) { _, context in fileChip.note(context) }
    // The draft was set from elsewhere: show it here too.
    .onChange(of: pane.composerDraft.text) { _, draft in if text != draft { text = draft } }
    // The gate change re-focuses: the field the human answered with replaced the composer,
    // so the keyboard died with it; one held elsewhere stays there.
    .onChange(of: atPrompt) { if atPrompt { focusAnchor.ifFree { takeFocus() } } }
    // The pane was embedded (a sidebar click): take the keyboard, like a terminal pane
    // does; in the key window only: a pane in a window behind the key one leaves that
    // window's keyboard alone.
    .onChange(of: pane.transcript.focusRequest) { focusAnchor.onRequest { takeFocus() } }
    // A refused submission (another watcher answered first) is back in the draft:
    // show it, ready to send again.
    .onChange(of: pane.transcript.returnedText) {
      text = pane.draft
      focusAnchor.ifFree { takeFocus() }
    }
    // ⌘V with images on the pasteboard: they join the pending attachments. On the
    // VStack, not the TextField — the field's own paste support validates only
    // string types, so an image-only pasteboard leaves Edit ▸ Paste disabled (the
    // beep); from here the image types register, strings still paste natively.
    .onPasteCommand(of: [UTType.png, UTType.tiff, UTType.image]) { _ in paste() }
      // Edit ▸ Paste (and ⌘V when this pane is on screen) routes through the app-wide
      // coordinator: image payloads go to the KEY WINDOW's composer, strings fall
      // through to the field. The wiring view registers this window's sink.
      .onAppear { sink.take(pasteImages) }
      .onChange(of: pane.baseURL?.path) { _, _ in sink.take(pasteImages) }
      .background { PasteWindowWiring(sink: sink) }
  }

  @State private var sink = ComposerSink()

  /// Gives the field the keyboard (now, or as it reaches a window).
  private func takeFocus() { focusTake &+= 1 }

  /// Pasteboard images into the microspace — the coordinator's image route (⌘V with
  /// an image-only board), and `onPasteCommand`'s. A local paste saves straight into
  /// the microspace's `tmp/pasted/`; a remote paste stages on this Mac, `scp`s the
  /// files to the host's `tmp/pasted/` over the session's SSH config (v1.24.0's
  /// bridge), cleans up the staging, and hangs the same chips as a local paste —
  /// the attachment note names microspace-relative paths either way.
  func pasteImages() {
    let images = PastedImage.readImages(from: NSPasteboard.general)
    guard !images.isEmpty else { return }
    if let target = pane.remoteTarget {
      pasteRemotely(images, to: target)
      return
    }
    guard let folder = pane.baseURL else {
      pasteStatus = "Paste has nowhere to go: the agent's directory is unknown."
      return
    }
    // A plain folder (an anonymous microspace) never has anything written in it.
    guard AnonymousMacroSpace.microspace(containing: folder) != nil else {
      pasteStatus = "Images can't be pasted in a plain folder: nothing is written in it."
      return
    }
    let stamp = PastedImage.stamp()
    let results = images.enumerated().map { offset, data in
      PastedImage.save(data, index: offset + 1, stamp: stamp, into: folder)
    }
    for case .file(let name, _) in results { attachments.append(name) }
    (pasteNote, pasteStatus) = PastedImage.report(results)
    takeFocus()
  }

  /// The remote half of a paste: stage → transfer → clean up. The chips hang only
  /// when the files actually landed; a failure keeps the status line honest and
  /// clears the staging either way (a re-paste is one ⌘V).
  private func pasteRemotely(_ images: [Data], to target: LaunchCommand.RemoteTarget) {
    guard !isTransferring else {
      pasteStatus = "Still transferring the last paste…"
      return
    }
    let stamp = PastedImage.stamp()
    let staging = SCPBridge.stagingDirectory(stamp: stamp)
    let (files, results) = SCPBridge.stage(images, stamp: stamp, into: staging)
    let report = PastedImage.report(results)
    guard !files.isEmpty else {
      SCPBridge.cleanUp(staging)
      pasteNote = nil
      pasteStatus = report.warnings ?? "Nothing on the pasteboard saved as an image."
      return
    }
    isTransferring = true
    pasteStatus = "Transferring \(files.count) image\(files.count == 1 ? "" : "s") to \(target.host.name)…"
    SCPBridge.transfer(files, to: target) { result in
      isTransferring = false
      SCPBridge.cleanUp(staging)
      switch result {
      case .success(let names):
        (pasteNote, pasteStatus) = report
        attachments.append(contentsOf: names)
        takeFocus()
      case .failure(let failure):
        pasteStatus = "Paste to \(target.host.name) failed — \(failure.message). (⌘V to retry.)"
      }
    }
  }

  /// A remote transfer is in flight: no second one until it settles.
  @State private var isTransferring = false

  /// The editor chip (fx-agents-arch's `editor-context-design.md`): the file the
  /// message tells the agent about, `EditorViews.swift · lines 42–48`, with an ✕ that
  /// leaves it out. Dimmed while MICA works: a queued message goes without it.
  private func editorChip(_ context: EditorContext) -> some View {
    HStack(spacing: 6) {
      HStack(spacing: 4) {
        Image(systemName: context.kind == .viewer ? "eye" : "text.cursor").font(.caption2)
        Text(context.label).font(.caption).lineLimit(1).truncationMode(.middle)
        Button {
          dismissedFocus = pane.editorFocus?.generation
        } label: {
          Image(systemName: "xmark.circle.fill").font(.caption2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Leave it out of this message; it comes back when you focus an editor again")
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(.quaternary.opacity(0.5), in: .capsule)
      .help("Sent with your message, so the agent knows what \"this\" means: \(context.path)")
      Spacer()
    }
    .padding(.leading, 4)
  }

  /// A file agent's chip (084231, macs-7): where the cursor is in its own file, `line 12`
  /// or `lines 12–15 selected`, with an ✕ that leaves it out until the cursor moves, the
  /// selection changes or the text is edited.
  private func fileAgentChip(_ context: EditorContext) -> some View {
    HStack(spacing: 6) {
      HStack(spacing: 4) {
        Image(systemName: "text.cursor").font(.caption2)
        Text(FileAgentChip.words(context)).font(.caption).lineLimit(1)
        Button {
          fileChip.dismiss(context)
        } label: {
          Image(systemName: "xmark.circle.fill").font(.caption2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Leave it out until the cursor moves or the text changes")
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(.quaternary.opacity(0.5), in: .capsule)
      .help("Sent with your message, so the agent knows where your cursor is")
      Spacer()
    }
    .padding(.leading, 4)
  }

  /// The pending pastes: name chips off to the right of an Attachments label, each
  /// with an ✕ to remove (the file stays on disk — removing undoes the attachment,
  /// not the save).
  private var attachmentChips: some View {
    HStack(spacing: 6) {
      Text("Attachments").font(.caption).foregroundStyle(.secondary)
      ForEach(attachments, id: \.self) { name in
        HStack(spacing: 4) {
          Text(name).font(.caption).lineLimit(1).truncationMode(.middle)
          Button {
            attachments.removeAll { $0 == name }
          } label: {
            Image(systemName: "xmark.circle.fill").font(.caption2)
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .help("Remove \(name) from this message")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.5), in: .capsule)
      }
      Spacer()
    }
    .padding(.leading, 4)
  }

  /// Images off the pasteboard into the microspace; with nothing image-shaped on
  /// it, the paste falls through (onPasteCommand only fires for the accepted types,
  /// and a text-only clipboard never gets here).
  private func paste() { pasteImages() }

  /// A one-line paste refusal/status, shown under the field until the next send.
  @State private var pasteStatus: String?
  /// What MACS did to the last paste on its way in (resized, re-encoded, its size),
  /// in grey under the warnings' orange; cleared when the message goes.
  @State private var pasteNote: String?

  /// A box the coordinator can hold weakly: the composer is a struct, so a stable
  /// class instance carries the paste call across identity changes. `method` is
  /// re-taken whenever the view re-renders (on appear, on a move of the microspace)
  /// so the closure never saves into a stale folder.
  final class ComposerSink: PasteSink {
    var method: () -> Void = {}
    /// The window this composer lives in (set where the sink is wired): the key monitor
    /// acts only on events of this window, since a window keeps its field's focus while
    /// it isn't key.
    weak var window: NSWindow?

    func take(_ newMethod: @escaping () -> Void) { method = newMethod }

    func pasteImages() { method() }
  }

  /// Puts the composer's sink on the record for the window it lives in: the paste
  /// coordinator resolves ⌘V per key window, so two documents never cross-deliver.
  private struct PasteWindowWiring: NSViewRepresentable {
    let sink: ComposerSink

    func makeNSView(context: Context) -> WiringView { WiringView(sink: sink) }

    func updateNSView(_ view: WiringView, context: Context) {
      view.sink = sink
      sink.window = view.window
    }

    final class WiringView: NSView {
      var sink: ComposerSink

      init(sink: ComposerSink) {
        self.sink = sink
        super.init(frame: .zero)
      }

      required init?(coder: NSCoder) { nil }

      override func viewDidMoveToWindow() {
        sink.window = window
        if let window {
          PasteCoordinator.shared.wire(sink, to: window)
        } else {
          PasteCoordinator.shared.forget(sink)
        }
      }
    }
  }

  private var placeholder: String {
    if let note = pane.composerNote { return note }
    if transcript.isAsleep { return "Message the file's agent (your first message makes it active)" }
    if !transcript.isRunning { return "MICA has ended. Restart it from the row's menu." }
    return atPrompt
      ? AgentPaneBody.promptPlaceholder(lineShell: pane.shells.lineShell.map(pane.shells.displayName))
      : "The agent is working… (Return queues for when it's done)"
  }

  /// The provider and context fill from MICA's last prompt — provider first (the human:
  /// who am I talking through, then how much room is left).
  /// The parked messages, sent one per returned prompt: each chip ✕ recalls its
  /// message to the field (removed from the queue, unsent, unfiled — editable
  /// before its turn comes).
  private var queueChips: some View {
    HStack(spacing: 6) {
      Text("Queued").font(.caption).foregroundStyle(.secondary)
      ForEach(Array(transcript.queuedMessages.enumerated()), id: \.offset) { index, message in
        HStack(spacing: 4) {
          Text(message).font(.caption).lineLimit(1).truncationMode(.middle)
          Button {
            // A shell composer's line takes its line-to-shell pair with it.
            if index == 0, let recalled = transcript.recallQueuedHead() {
              pane.forgetQueuedShellLine(recalled)
              text = recalled
              attachments = []
              takeFocus()
            } else if let removed = transcript.removeQueued(at: index) {
              pane.forgetQueuedShellLine(removed)
            }
          } label: {
            Image(systemName: "xmark.circle.fill").font(.caption2)
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .help(index == 0 ? "Recall this message to the composer" : "Remove from the queue")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: .rect(cornerRadius: 6))
      }
    }
  }

  /// Lines sent to the harness's queue that its summary doesn't list yet (175625): they
  /// leave the field at Enter and show here at once, in a sending look. A line the
  /// connection dropped says "not sent"; a click puts its text back in the field.
  private var sendingChips: some View {
    HStack(spacing: 6) {
      Text("Queued").font(.caption).foregroundStyle(.secondary)
      ForEach(pane.transcript.queuedSends) { send in
        HStack(spacing: 4) {
          if send.state == .notSent {
            Image(systemName: "exclamationmark.triangle").font(.caption2)
          } else {
            ProgressView().controlSize(.mini)
          }
          Text(send.text).font(.caption).lineLimit(1).truncationMode(.middle)
          if let note = SendingChipWords.note(for: send.state) {
            Text(note).font(.caption2)
          }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: .rect(cornerRadius: 6))
        .onTapGesture {
          guard send.state == .notSent else { return }
          pane.putBackQueuedSend(send.id)
        }
        .accessibilityIdentifier("sending-chip")
        .help(send.state == .notSent ? "Not sent. Click to put it back in the composer" : "Sending")
      }
    }
  }

  /// The harness's queue for the session (the harness path, fx-macroharness 0.9.0), in
  /// send order: the watchers' lines, then mail's. The harness sends them, one per
  /// returned prompt. A watcher's ✕ takes it back (the first one back into the field,
  /// as the composer's own queue recalls its head); mail's has none. One another client
  /// queued (the phone, say) is marked.
  private var harnessQueueChips: some View {
    HStack(spacing: 6) {
      Text("Queued").font(.caption).foregroundStyle(.secondary)
      ForEach(Array(pane.harnessQueue.lines.enumerated()), id: \.element.id) { index, entry in
        HStack(spacing: 4) {
          if entry.isFromAnotherClient {
            Image(systemName: "iphone")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .help("Queued from another client")
          } else if !entry.isWithdrawable {
            Image(systemName: "envelope")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .help("Queued for mail: the harness sends it at the next prompt")
          }
          // Lines added to one entry are joined by a blank line: shown as one, with
          // the whole text on hover.
          Text(QueuedChipText.text(entry.text)).font(.caption).lineLimit(1)
            .truncationMode(.middle)
            .help(entry.text)
          if entry.isWithdrawable {
            Button {
              if index == 0 {
                text = entry.text
                attachments = []
                takeFocus()
              }
              pane.withdraw(entry)
            } label: {
              Image(systemName: "xmark.circle.fill").font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(index == 0 ? "Recall this message to the composer" : "Remove from the queue")
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: .rect(cornerRadius: 6))
      }
    }
  }

  /// The status block's chain: what the agent runs on.
  private var chain: String? {
    TranscriptStatus.trail(
      provider: transcript.provider, account: transcript.account, tier: transcript.tier,
      model: transcript.model)
  }

  /// The chain's tooltip: the provider's label (163713), the starting one while the
  /// `Starts on` line shows.
  private var statusHelp: String? {
    TranscriptStatus.labelHelp(startsOn == nil ? transcript.provider : pane.startsWith?()?.provider)
  }

  /// What the agent will start with, dimmed in the live line's place (054643): while the
  /// file's agent sleeps, or mid-start; nil otherwise, or when the harness sent nothing.
  private var startsOn: String? {
    TranscriptStatus.startsWith(
      pane.startsWith?(), asleep: transcript.isAsleep, provider: transcript.provider,
      micaVersion: transcript.micaVersion)
  }

  /// Sends, or queues while MICA works: added to the queued message when one can take it,
  /// unless `asNew` (⌥Return).
  private func send(asNew: Bool = false) {
    // A scope command (022606) is FXMacroscope's: it never reaches the agent. One that ran,
    // or had nothing to do, empties the field; a note leaves the line there to fix. With an
    // image pasted it sends nothing, and says to send the image on its own.
    if !attachments.isEmpty, let name = ScopeCommand.name(in: text) {
      pasteNote = ScopeCommand.withImageNote(name)
      return
    }
    if let command = ScopeCommand.parse(text) {
      let note: String? =
        switch command {
        case .menu(let name, let item):
          ScopeMenu.note(ScopeMenu.perform(item, in: NSApp?.mainMenu), command: name)
        case .elsewhere(let name): ScopeCommand.elsewhereNote(name)
        case .usage(let usage): usage
        }
      pasteNote = note
      if note == nil { text = "" }
      return
    }
    let composing = text.trimmingCharacters(in: .newlines)
    var message = composing
    if let note = PastedImage.attachmentNote(attachments.map({ "tmp/pasted/\($0)" })) {
      // The note is the model's cue to read-binary each file — that result's
      // promotion is what puts the image on the wire. A bare attachment (no
      // text) still reads as a line to MICA.
      message = (message.isEmpty ? "See the attached image(s)." : message) + note
    }
    // Mid-turn (MICA working): the message parks in the visible queue and drains
    // when the prompt gate returns — the thought is neither stuck nor lost. The
    // composer empties either way; the queue rides the transcript (the harness, on
    // the harness path), so it survives a session switch.
    if !atPrompt {
      if pane.queue(message, editorContext: editorContext, asNew: asNew) {
        text = ""
        attachments = []
        pasteNote = nil
      }
      return
    }
    pane.submit(message, editorContext: editorContext)
    text = ""
    attachments = []
    pasteNote = nil
  }

  /// Installs the ↑/↓ watcher. A local NSEvent monitor reaches bare arrows before the
  /// field's text view (`ComposerNSTextView`) consumes them; it filters
  /// harder than it sounds: this composer's field must hold focus, the key must be a
  /// bare Up or Down (no modifiers), the event must be this composer's window's (a window
  /// keeps its field's focus while it isn't key, so the app-wide monitor would otherwise
  /// act on another window's field), the pane must be at the prompt, and the caret must
  /// be on the field's first line for ↑ or its last for ↓ (`ComposerCaret`: in a
  /// multi-line draft the arrows move the caret, as in any editor, the human 7 Nov) —
  /// otherwise the event passes through untouched. Returning nil swallows the key;
  /// SwiftUI's binding then shows the history text with the caret at its end
  /// (onChange(of: text) keeps `pane.draft` in step with whatever shows, so the pane
  /// set the half-typed message aside on entering the walk, and ↓ back brings that
  /// back exactly). Monitors fire on the main thread; the pane is MainActor, hence the
  /// assumeIsolated.
  private func installArrowMonitor() {
    arrowMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      [weak pane] event in
      guard let pane, self.focused else { return event }
      // Only this composer's own window: a window keeps its field's focus while it isn't
      // key, and this monitor is app-wide.
      let ours = MainActor.assumeIsolated { event.window != nil && event.window === sink.window }
      guard ours else { return event }
      // The Return key is the text view's own (`ComposerNSTextView.takesReturn`).
      let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
      guard modifiers.isEmpty else { return event }
      let up = event.keyCode == 126
      guard up || event.keyCode == 125 else { return event }
      let editor = event.window?.firstResponder as? ComposerNSTextView
      let walked = MainActor.assumeIsolated {
        guard pane.transcript.gate == .prompt else { return false }
        if let editor, !ComposerCaret.isOnEdgeLine(of: editor, up: up) { return false }
        guard let replacement = pane.walkHistory(up: up) else { return false }
        text = replacement
        // The caret goes to the end, once the binding has reached the field: there ↓
        // walks on at once, and ↑ climbs a multi-line entry a line at a time.
        DispatchQueue.main.async { ComposerCaret.moveToEnd(of: editor) }
        return true
      }
      return walked ? nil : event
    }
  }
}

/// One editor context per message (103935).
enum MessageContext {
  /// The attached file's, as its chip lets it through (`shown`: nil after its ✕, never
  /// falling back to another); else the focused editor's, where the setting sends it
  /// (`focused`).
  static func choose(
    own: EditorContext?, shown: (EditorContext) -> EditorContext?,
    focused: () -> EditorContext?
  ) -> EditorContext? {
    if let own { return shown(own) }
    return focused()
  }
}

/// The Return rule of every `ComposerTextView` (the composer's and the question card's):
/// only a bare Return (or the keypad's Enter) sends; with
/// ⌘, ⇧, ⌥ or ⌃, alone or together, it inserts a newline instead. Caps Lock, the
/// keypad and function flags don't count as modifiers. While an input method is
/// composing (marked text), Return belongs to it.
enum ComposerReturnKey {
  static let returnKeyCode: UInt16 = 36
  static let keypadEnterKeyCode: UInt16 = 76
  static let modifierMask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

  nonisolated static func insertsNewline(
    keyCode: UInt16, modifiers: NSEvent.ModifierFlags, hasMarkedText: Bool
  ) -> Bool {
    guard keyCode == returnKeyCode || keyCode == keypadEnterKeyCode else { return false }
    guard !hasMarkedText else { return false }
    return !modifiers.intersection(modifierMask).isEmpty
  }

  /// ⌥Return alone: while a queued message can take more, it queues a new one instead of
  /// breaking the line (the caller checks the queue).
  nonisolated static func queuesAsNew(
    keyCode: UInt16, modifiers: NSEvent.ModifierFlags, hasMarkedText: Bool
  ) -> Bool {
    guard keyCode == returnKeyCode || keyCode == keypadEnterKeyCode else { return false }
    guard !hasMarkedText else { return false }
    return modifiers.intersection(modifierMask) == .option
  }
}

/// A queued entry's chip text: lines added to one entry (joined by a blank line, the
/// harness's append) show as one line, ` · ` between them.
enum QueuedChipText {
  static func text(_ text: String) -> String {
    text.components(separatedBy: "\n\n")
      .map { $0.replacingOccurrences(of: "\n", with: " ") }
      .joined(separator: " · ")
  }
}

/// Where the composer's caret sits, for its ↑/↓: history walks only from the first line
/// (↑) or the last (↓), as in Messages. Lines are visual (a long line that wraps is
/// several): the field's TextKit 2 line fragments say where each visual line
/// starts. With no TextKit 2 layout they fall back to logical lines.
@MainActor
enum ComposerCaret {
  static func isOnEdgeLine(of editor: NSTextView, up: Bool) -> Bool {
    let string = editor.string as NSString
    let selection = editor.selectedRange()
    let caret = up ? selection.location : NSMaxRange(selection)
    let edge = up ? 0 : string.length
    if string.length == 0 || caret == edge { return true }
    // A newline between the caret and the edge settles it; otherwise the caret is on
    // the edge's logical line, and wrapping decides.
    guard isOnEdgeLogicalLine(string as String, caret: caret, up: up) else { return false }
    guard let starts = visualLineStarts(of: editor), !starts.isEmpty else { return true }
    let line = starts.lastIndex { $0 <= caret } ?? 0
    return up ? line == 0 : line == starts.count - 1
  }

  /// Where each visual line of the field begins, as UTF-16 offsets, in order; nil with no
  /// TextKit 2 layout. A composer's draft is short, so it's all laid out first.
  private static func visualLineStarts(of editor: NSTextView) -> [Int]? {
    guard let layout = editor.textLayoutManager, let content = layout.textContentManager
    else { return nil }
    let document = layout.documentRange
    layout.ensureLayout(for: document)
    var starts: [Int] = []
    layout.enumerateTextLayoutFragments(from: document.location, options: [.ensuresLayout]) {
      fragment in
      let base = content.offset(from: document.location, to: fragment.rangeInElement.location)
      starts += fragment.textLineFragments.map { base + $0.characterRange.location }
      return true
    }
    return starts
  }

  /// The fallback: no newline between the caret (a UTF-16 offset) and the text's edge.
  nonisolated static func isOnEdgeLogicalLine(_ string: String, caret: Int, up: Bool) -> Bool {
    let text = string as NSString
    let caret = min(max(caret, 0), text.length)
    let range =
      up
      ? NSRange(location: 0, length: caret)
      : NSRange(location: caret, length: text.length - caret)
    return text.rangeOfCharacter(from: .newlines, options: [], range: range).location == NSNotFound
  }

  static func moveToEnd(of editor: NSTextView?) {
    guard let editor else { return }
    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
  }
}

/// The approval card's geometry, from the locked mockup (020349 E, `svg:778-803`).
/// - **Points** are from the bar's top, just under the rule above it (the mockup's y 403),
///   and from the card's left edge, inside its 16-point inset.
/// - **Rows:** the heading's, then per command a caption's (with several) and a field's, then
///   the rule, the comment field and the buttons; each row's height comes from here, so the
///   card's height is `height(commands:)`.
enum ApprovalCardMetrics {
  /// Left and right of everything on the card (`svg:779`).
  static let inset: CGFloat = 16
  static let iconTop: CGFloat = 16
  static let headingX: CGFloat = 22
  static let headingBaseline: CGFloat = 28
  /// The first "Command N of M" caption's baseline (`svg:784`).
  static let firstCaptionBaseline: CGFloat = 55
  /// From a caption's baseline to its field's top.
  static let captionToField: CGFloat = 8
  /// From a field's bottom to the next caption's baseline (`svg:787`).
  static let fieldToCaption: CGFloat = 22
  /// A sole command has no caption: its field's top (the mockup draws none; 8 under the
  /// heading's descent, as a caption's field sits).
  static let soleFieldTop: CGFloat = 45
  static let fieldHeight: CGFloat = 34
  /// A field's or a button's text: in from the left, and its baseline from the top.
  static let textX: CGFloat = 10
  static let textBaseline: CGFloat = 19
  /// From the last field's bottom to the rule's top (its centre 16.5 below, `svg:792`).
  static let fieldToRule: CGFloat = 16
  static let ruleToComment: CGFloat = 15
  static let commentHeight: CGFloat = 30
  static let commentToButtons: CGFloat = 10
  static let buttonHeight: CGFloat = 30
  static let buttonGap: CGFloat = 8
  /// Left and right of a button's title, for a button the mockup doesn't size.
  static let buttonPadding: CGFloat = 18
  static let bottom: CGFloat = 16

  /// The heading's row: down to the first caption's row, or to a sole field.
  static func headingHeight(captioned: Bool) -> CGFloat {
    captioned ? firstCaptionBaseline - fieldToCaption : soleFieldTop
  }

  /// A caption's row, its baseline `fieldToCaption` down: from the field above (or the
  /// heading's row) to its own field.
  static let captionHeight = fieldToCaption + captionToField

  /// Each command field's top.
  static func fieldTops(commands: Int) -> [CGFloat] {
    let captioned = commands > 1
    let step = (captioned ? captionHeight : 0) + fieldHeight
    let first = headingHeight(captioned: captioned) + (captioned ? captionHeight : 0)
    return (0..<max(commands, 1)).map { first + step * CGFloat($0) }
  }

  /// The rule's top, under the last field.
  static func ruleTop(commands: Int) -> CGFloat {
    (fieldTops(commands: commands).last ?? 0) + fieldHeight + fieldToRule
  }

  static func commentTop(commands: Int) -> CGFloat {
    ruleTop(commands: commands) + StaticTranscriptStyle.hairlineWidth + ruleToComment
  }

  static func buttonsTop(commands: Int) -> CGFloat {
    commentTop(commands: commands) + commentHeight + commentToButtons
  }

  /// The whole card, for single-line commands.
  static func height(commands: Int) -> CGFloat {
    buttonsTop(commands: commands) + buttonHeight + bottom
  }

  /// The mockup's width for a button it draws (`svg:797-801`); nil for any other, which takes
  /// its title's width and `buttonPadding` each side.
  static func buttonWidth(_ title: String) -> CGFloat? {
    switch title {
    case "Deny": 64
    case "Approve for 5 Minutes": 168
    case "Approve": 84
    default: nil
    }
  }

  /// The card's type: the transcript's body font, and its line's measures for placing a
  /// baseline. Main actor: the font is the transcript style's.
  @MainActor static var font: Font { Font(StaticTranscriptStyle.body as CTFont) }
  @MainActor static var ascender: CGFloat { StaticTranscriptStyle.body.ascender }
  @MainActor static var descender: CGFloat { StaticTranscriptStyle.body.descender }
  @MainActor static var lineHeight: CGFloat { ascender - descender + StaticTranscriptStyle.body.leading }
}

/// The call an approval waits on, for the card's heading (020349 E, S5.18 and S5.19): the
/// transcript's latest call, the one its cell marks waiting (`StaticSharedRows.waiting`).
struct ApprovalWaitingCall: Equatable {
  /// Its name as its cell's tag says it (`StaticSharedRows.toolName`): `run-shell`.
  var tool: String
  /// It runs outside the sandbox: MICA's `sandboxed` flag when it sent one, else the call's
  /// own `unsandboxed: true` or an `-unsandboxed` name, as the cell's badge reads it.
  var unsandboxed: Bool
  /// Its display arguments and the arguments it sent (nil from an older MICA), so the card
  /// splits its commands as its cell does (`ToolCallsLook.commands`, 020349, S5.3).
  var args = ""
  var arguments: [String: MicaJSONValue]? = nil

  /// Nil with no call in the transcript.
  @MainActor init?(_ transcript: MicaTranscript) {
    guard
      let entry = transcript.entries.last(where: { if case .tool = $0.content { true } else { false } }),
      case .tool(let name, let args, _, _, let arguments) = entry.content
    else { return nil }
    tool = StaticSharedRows.toolName(name)
    self.args = args
    self.arguments = arguments
    unsandboxed =
      entry.sandboxed.map { !$0 }
      ?? MicaReplay.ranUnsandboxed(tool: ToolFormat.normalized(name), arguments: arguments ?? [:])
  }

  init(tool: String, unsandboxed: Bool) {
    self.tool = tool
    self.unsandboxed = unsandboxed
  }

  /// The heading's icon: the one its cell's tag draws.
  var glyph: TranscriptGlyph { .icon(forTool: tool) }
}

/// A transcript glyph in SwiftUI: drawn by `TranscriptGlyph.draw` in a flipped view, 14 × 14
/// at the top left, with the unsandboxed badge over it when `badge` (the cells' offset).
struct TranscriptGlyphImage: NSViewRepresentable {
  let glyph: TranscriptGlyph
  let badge: Bool
  let color: NSColor

  func makeNSView(context: Context) -> TranscriptGlyphView { TranscriptGlyphView() }

  func updateNSView(_ view: TranscriptGlyphView, context: Context) {
    view.glyph = glyph
    view.badge = badge
    view.color = color
  }
}

/// `TranscriptGlyphImage`'s view.
final class TranscriptGlyphView: NSView {
  var glyph = TranscriptGlyph.terminal { didSet { if glyph != oldValue { needsDisplay = true } } }
  var badge = false { didSet { if badge != oldValue { needsDisplay = true } } }
  var color = StaticTranscriptStyle.onBackgroundSecondary { didSet { needsDisplay = true } }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    let side = StaticTranscriptStyle.glyphSide
    let rect = CGRect(x: 0, y: 0, width: side, height: side)
    glyph.draw(in: rect, color: color)
    if badge {
      let offset = StaticTranscriptStyle.badgeOffset
      TranscriptGlyph.badgeUnsandboxed.draw(in: rect.offsetBy(dx: offset.x, dy: offset.y), color: color)
    }
  }
}

/// `content` with its first baseline `baseline` below the top of a full-width row `height`
/// tall, `x` in from its left.
struct BaselineRow<Content: View>: View {
  let height: CGFloat
  let baseline: CGFloat
  var x: CGFloat = 0
  @ViewBuilder let content: Content

  var body: some View {
    // A copy, so the guide's closure captures a number, not the generic view.
    let baseline = baseline
    Color.clear
      .frame(maxWidth: .infinity)
      .frame(height: height)
      .overlay(alignment: .topLeading) {
        content
          .alignmentGuide(.top) { $0[.firstTextBaseline] - baseline }
          .padding(.leading, x)
      }
  }
}

/// The card's buttons (`svg:796-803`): 30 high, radius 6, the title primary and centred, its
/// baseline 19 down; `width` when the mockup sizes the button (`ApprovalCardMetrics.buttonWidth`),
/// else the title's and 18 each side.
struct ApprovalButtonStyle: ButtonStyle {
  let fill: NSColor
  let width: CGFloat?

  func makeBody(configuration: Configuration) -> some View {
    typealias M = ApprovalCardMetrics
    return configuration.label
      .font(M.font)
      .foregroundStyle(Color(nsColor: StaticTranscriptStyle.primaryInk))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, width == nil ? M.buttonPadding : 0)
      .padding(.top, M.textBaseline - M.ascender)
      .frame(width: width, height: M.buttonHeight, alignment: .top)
      .background(
        RoundedRectangle(cornerRadius: StaticTranscriptStyle.fieldRadius).fill(Color(nsColor: fill)))
      .opacity(configuration.isPressed ? 0.8 : 1)
      .contentShape(Rectangle())
  }
}

/// MICA asks to run something: the card the locked mockup draws (020349 E, `svg:778-803`).
/// - **The heading:** the waiting call's icon (its badge when it runs outside), then its tool
///   name in bold and " needs your approval" (" to run outside the sandbox" when it does).
/// - **The commands:** one field each, headed "Command N of M" when there are several; a
///   long one scrolls sideways.
/// - **Then** a rule, the comment field (the comment rides along to MICA) and the buttons,
///   right-aligned: Deny, the read pass or five minutes where offered, and Approve.
/// - **A Chrome prompt** that offers a read pass shows "Approve reads on HOST" (answer `r`)
///   in place of "Approve for 5 Minutes" (`ApprovalOffer`, scopekit 6.16.0).
/// - **A gate with choices** (the cold-resume gate, macs-7) shows a button per choice
///   instead (`ApprovalChoiceButtons`), under "Choose"; a yes/no/cancel question shows its
///   text plain under "Question" (scki's `ApprovalChoices.card`, which the iOS app's card
///   uses too); both keep scopekit's heading, with the info icon.
struct ApprovalCard: View {
  let command: String
  let pane: ProtocolPane
  @FocusState private var focused: Bool
  @State private var focusAnchor = FocusAnchor()

  private typealias M = ApprovalCardMetrics
  private typealias S = StaticTranscriptStyle

  var body: some View {
    let card = ApprovalChoices.card(command: command, choices: pane.transcript.gateChoices)
    // Only an Approve card (no choices) splits, one field per command (113518); one answer
    // covers the whole run. A choices card's text stays whole, and wraps.
    let whole = card.plain || choices != nil
    let waiting = whole ? nil : ApprovalWaitingCall(pane.transcript)
    // The waiting call's own command, never its other arguments' lines (020349, S5.3); with
    // no call found, the card's text as before.
    let commands =
      whole
      ? [card.text]
      : waiting.map { ToolCallsLook.commands(in: $0.args, arguments: $0.arguments) }
        ?? ToolCallsLook.commands(in: card.text)
    VStack(alignment: .leading, spacing: 0) {
      headingRow(Self.heading(waiting: waiting, fallback: card.heading), waiting: waiting)
        .frame(height: M.headingHeight(captioned: commands.count > 1))
      ForEach(Array(commands.enumerated()), id: \.offset) { index, text in
        // Several commands are headed "Command 1 of 2" (mockup section 5, 162410).
        if commands.count > 1 {
          BaselineRow(height: M.captionHeight, baseline: M.fieldToCaption) {
            Text(Self.commandCaption(index: index, of: commands.count))
              .font(M.font.bold())
              .foregroundStyle(Color(nsColor: S.onBackgroundSecondary))
          }
        }
        if whole { wrappingField(text) } else { commandField(text) }
      }
      Color.clear.frame(height: M.fieldToRule)
      Rectangle().fill(Color(nsColor: S.backgroundRule)).frame(height: S.hairlineWidth)
      Color.clear.frame(height: M.ruleToComment)
      commentField
      Color.clear.frame(height: M.commentToButtons)
      HStack(spacing: M.buttonGap) {
        Spacer(minLength: 0)
        if let choices {
          choiceButtons(choices)
        } else {
          plainButtons
        }
      }
      .frame(height: M.buttonHeight)
      Color.clear.frame(height: M.bottom)
    }
    .padding(.horizontal, M.inset)
    // No .onAppear focus: an approval can open while the human is typing, and the
    // field must not swallow their sentence. The row click (an embed bump) is the
    // explicit turn to this session, and that one focuses the comment field (in the key
    // window only: `ComposerFocus`).
    .background(ComposerFocusAnchor(anchor: focusAnchor))
    .onChange(of: pane.transcript.focusRequest) { focusAnchor.onRequest { focused = true } }
  }

  /// The head of one of several commands, counted from 1: `Command 1 of 2`.
  static func commandCaption(index: Int, of count: Int) -> String {
    "Command \(index + 1) of \(count)"
  }

  /// The comment field's hint, as the mockup words it.
  static let commentPlaceholder = "Comment, sent with your answer (optional)"

  /// The heading's words (020349 S5.19): the waiting call's tool name in bold, then " needs
  /// your approval", and " to run outside the sandbox" when it runs there. With no waiting
  /// call (a gate with choices, a question), scopekit's heading, all bold.
  static func heading(waiting: ApprovalWaitingCall?, fallback: String) -> AttributedString {
    guard let waiting else {
      var whole = AttributedString(fallback)
      whole.inlinePresentationIntent = .stronglyEmphasized
      return whole
    }
    var name = AttributedString(waiting.tool)
    name.inlinePresentationIntent = .stronglyEmphasized
    let rest = waiting.unsandboxed ? " needs your approval to run outside the sandbox" : " needs your approval"
    return name + AttributedString(rest)
  }

  /// The icon (14 × 14, 16 down; the badge when the call runs outside) and the heading, its
  /// baseline 28 down and 22 in (`svg:780-782`), on the background's own inks.
  private func headingRow(_ heading: AttributedString, waiting: ApprovalWaitingCall?) -> some View {
    ZStack(alignment: .topLeading) {
      BaselineRow(height: M.headingHeight(captioned: true), baseline: M.headingBaseline, x: M.headingX) {
        Text(heading)
          .font(M.font)
          .foregroundStyle(Color(nsColor: S.onBackgroundPrimary))
          .lineLimit(1)
          .truncationMode(.tail)
          .padding(.trailing, M.headingX)
      }
      TranscriptGlyphImage(
        glyph: waiting?.glyph ?? .info, badge: waiting?.unsandboxed == true,
        color: S.onBackgroundSecondary
      )
      .frame(width: M.headingX, height: M.headingX)
      .padding(.top, M.iconTop)
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }

  /// A field's box (`svg:785`): `fieldFill`, outlined `fieldStroke`, radius 6.
  private var fieldBox: some View {
    let shape = RoundedRectangle(cornerRadius: S.fieldRadius)
    return shape.fill(Color(nsColor: S.fieldFill))
      .overlay(shape.stroke(Color(nsColor: S.fieldStroke), lineWidth: S.hairlineWidth))
  }

  /// One command in its field, 34 high, the text 10 in and its baseline 19 down; a long one
  /// scrolls sideways, as a panel field does (020349 E), never wraps.
  private func commandField(_ text: String) -> some View {
    ScrollView(.horizontal) {
      Text(text)
        .font(M.font)
        .foregroundStyle(Color(nsColor: S.primaryInk))
        .fixedSize()
        .padding(.horizontal, M.textX)
        .padding(.top, M.textBaseline - M.ascender)
        .frame(height: M.fieldHeight, alignment: .topLeading)
        .modifier(CopyCardText(text: text))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: M.fieldHeight)
    .background(fieldBox)
    .clipShape(RoundedRectangle(cornerRadius: S.fieldRadius))
  }

  /// A choices card's or a question's text, whole, in a field: wrapped, 18 a line, the first
  /// baseline 19 down and 15 under the last, so one line is a command field's 34.
  private func wrappingField(_ text: String) -> some View {
    Text(text)
      .font(M.font)
      .foregroundStyle(Color(nsColor: S.primaryInk))
      .lineSpacing(S.lineSpacing - M.lineHeight)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, M.textX)
      .padding(.top, M.textBaseline - M.ascender)
      .padding(.bottom, M.fieldHeight - M.textBaseline + M.descender)
      .frame(minHeight: M.fieldHeight, alignment: .topLeading)
      .background(fieldBox)
      .modifier(CopyCardText(text: text))
  }

  /// The comment field (`svg:794-795`): a field 30 high, its text 10 in, baseline 19 down.
  /// The pane holds the comment, so Agent › Stop the Turn (⌘.) denies with it too.
  private var commentField: some View {
    BaselineRow(height: M.commentHeight, baseline: M.textBaseline, x: M.textX) {
      TextField(
        Self.commentPlaceholder, text: Bindable(pane.approvalComment).text,
        prompt: Text(Self.commentPlaceholder).foregroundStyle(Color(nsColor: S.secondaryInk))
      )
      .textFieldStyle(.plain)
      .font(M.font)
      .foregroundStyle(Color(nsColor: S.primaryInk))
      .focused($focused)
      // Return approves nothing, here or anywhere on the card (macs-7, 29 Nov): an
      // approval takes a click on Approve. A gate with choices keeps Command-Return on
      // its default (arch's earlier ruling); Command-period denies or cancels, never
      // Escape (061834).
      .padding(.trailing, M.textX)
    }
    .background(fieldBox)
  }

  /// A button's look: the accent for the one that approves, else `buttonFill`.
  private func look(_ title: String, prominent: Bool = false) -> ApprovalButtonStyle {
    ApprovalButtonStyle(fill: prominent ? S.accent : S.buttonFill, width: M.buttonWidth(title))
  }

  /// What is typed in the comment field.
  private var comment: String { pane.approvalComment.text }

  /// The gate's choices, when it offers them; nil keeps Deny and Approve.
  private var choices: ApprovalChoiceButtons? { ApprovalChoiceButtons(pane.transcript.gateChoices) }

  /// A button per choice, answering with its id: Cancel on Command-period, the default prominent
  /// and on Command-Return, never plain Return. No read pass and no five minutes: the
  /// choices are the whole answer.
  private func choiceButtons(_ choices: ApprovalChoiceButtons) -> some View {
    HStack(spacing: M.buttonGap) {
      ForEach(choices.buttons) { choice in
        if choice.isDefault {
          Button(choice.label) { pane.decide(choice.id, comment: comment) }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(look(choice.label, prominent: true))
        } else if choice.isCancel {
          Button(choice.label) { pane.decide(choice.id, comment: comment) }
            .keyboardShortcut(InterruptButton.shortcut)
            .buttonStyle(look(choice.label))
        } else {
          Button(choice.label) { pane.decide(choice.id, comment: comment) }
            .buttonStyle(look(choice.label))
        }
      }
    }
  }

  /// Deny, the read pass or five minutes where offered, and Approve.
  private var plainButtons: some View {
    HStack(spacing: M.buttonGap) {
      Button("Deny") { pane.decide("n", comment: comment) }
        .keyboardShortcut(InterruptButton.shortcut)
        .buttonStyle(look("Deny"))
      let offer = pane.transcript.approvalOffer ?? ApprovalOffer()
      if let title = offer.readPassTitle {
        Button(title) { pane.decide(ApprovalOffer.readPassAnswer, comment: comment) }
          .help(offer.readPassHelp ?? "")
          .buttonStyle(look(title))
      }
      // Not at a read-pass prompt, nor for a `chrome-*` command (MICA opens no pass
      // there): `ProtocolPane.offersFiveMinutes`.
      if pane.offersFiveMinutes {
        Button("Approve for 5 Minutes") { pane.decide("5", comment: comment) }
          .help("Approve this, and every unsandboxed call for the next five minutes")
          .buttonStyle(look("Approve for 5 Minutes"))
      }
      Button("Approve") { pane.decide("y", comment: comment) }
        .buttonStyle(look("Approve", prominent: true))
    }
  }
}

/// MICA asks the human a question: its words, and a multi-line answer.
private struct QuestionCard: View {
  let request: String
  let pane: ProtocolPane
  /// The question's tallest, past which it scrolls inside the card (`QuestionScroll`).
  let maxQuestionHeight: CGFloat
  @State private var answer = ""
  @State private var focused = false
  /// Bumped to give the answer box the keyboard (`ComposerTextView.focusRequest`).
  @State private var focusRequest = 0
  @State private var focusAnchor = FocusAnchor()
  @Environment(\.transcriptStyle) private var style

  var body: some View {
    VStack(alignment: .leading, spacing: TranscriptStyle.entryGap) {
      Label("Agent Asks", systemImage: "questionmark.bubble.fill")
        .font(style.body.bold())
        .transcriptTone(.accent)
      // The question is markdown, drawn as a reply's text is (lists, code, links).
      // A long one scrolls inside the card, so the answer field and the buttons stay in
      // sight and the transcript keeps its room (macs-4).
      QuestionScroll(maxHeight: maxQuestionHeight) {
        TranscriptMarkdownView(markdown: request).modifier(CopyCardText(text: request))
      }
      // The composer's text view, so the keys are the composer's (175512): Return sends,
      // ⌥, ⇧, ⌃ or ⌘ with Return breaks the line. Empty answers stay unsent, like the button.
      ComposerTextView(
        text: $answer, focused: $focused, focusRequest: focusRequest,
        placeholder: "Your answer", onSubmit: send
      )
      .composerPlaceholder("Your answer", shown: answer.isEmpty)
      .composerCard(focused: focused, emergency: pane.transcript.emergency)
      HStack(spacing: TranscriptStyle.entryGap) {
        Button("Withdraw") { pane.interrupt() }
          .help("Answer nothing: the agent ends the turn")
        Button("Send") { send() }
          .buttonStyle(.borderedProminent)
          .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      // Every button on one side (left), like the approval card.
    }
    // As the composer: unasked only when nothing holds the keyboard; asked, in the key
    // window only (`ComposerFocus`).
    .background(ComposerFocusAnchor(anchor: focusAnchor))
    .onAppear { focusAnchor.onAppear { focusRequest += 1 } }
    .onChange(of: pane.transcript.focusRequest) { focusAnchor.onRequest { focusRequest += 1 } }
  }

  private func send() {
    let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    pane.submit(text)
  }
}

/// The question card's question in a scroll view of its own (macs-4; isos's `AskScroll`):
/// as tall as the text, up to `maxHeight`, then scrolling inside the card. Without it a
/// long question (markdown: a big list, a code block) pushed the transcript up.
struct QuestionScroll<Content: View>: View {
  let maxHeight: CGFloat
  @ViewBuilder let content: Content

  /// The text's own height, measured: a ScrollView alone would take all it's offered.
  @State private var contentHeight: CGFloat = 0

  var body: some View {
    ScrollView {
      content
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }
    .frame(height: QuestionCap.height(content: contentHeight, max: maxHeight))
    .scrollBounceBehavior(.basedOnSize)
  }
}

/// How tall the question card's question may grow (`QuestionScroll`).
enum QuestionCap {
  /// The share of the pane a question may take: a third, as the phone's card.
  nonisolated static let paneShare: CGFloat = 1.0 / 3.0
  /// The least cap, for a short pane.
  nonisolated static let minimumCap: CGFloat = 80

  /// The cap for a pane `paneHeight` tall: its share, never under `minimumCap`; a pane not
  /// yet measured (0) gets the share of a 600-point one, as the phone does.
  nonisolated static func cap(paneHeight: CGFloat) -> CGFloat {
    max(minimumCap, (paneHeight > 0 ? paneHeight : 600) * paneShare)
  }

  /// The text's height while it fits, the cap once it doesn't.
  nonisolated static func height(content: CGFloat, max cap: CGFloat) -> CGFloat {
    min(content, cap)
  }
}

extension AgentPaneBody {
  /// The composer's placeholder at the prompt: it names the shell `$` lines run in, in a
  /// session with shells (macs-9, L2: the shell last shown, else `1`).
  static func promptPlaceholder(lineShell: String?) -> String {
    guard let lineShell else { return "Message the agent, a /command or a $ line" }
    return "Message the agent, a /command or a $ line ($ runs in shell \(lineShell))"
  }
}

/// The lines under the composer's field: the status block (142724, scopekit's
/// `ComposerStatusView`: the chain on top, the context bar and `42% of context` below, the
/// cache ring and its time at the right), then the last paste's note and warning. Each line
/// is line-limited (v1.195.1), so no chain or paste report, however long, can grow the footer
/// (`TextLimitsTests`). The ring is a live timeline (scopekit's `CacheCountdownSchedule`)
/// while the pane is shown, drawn once with no timeline while it is hidden (`live: false`).
/// Its body is several views, laid out by the composer's stack.
struct ComposerFooterNotes: View {
  let chain: String?
  let contextPercent: Int?
  /// The percent is the harness's estimate before the first real call: drawn `~38%` (175632).
  var contextEstimate: Bool = false
  let cacheExpiresAt: Date?
  let paneShown: Bool
  let pasteNote: String?
  let pasteStatus: String?
  /// The dimmed `Starts on …` line of an agent that isn't running (054643): in the status
  /// block's place, with no bar and no ring. Nil while the block shows.
  var startsOn: String? = nil
  /// The chain's tooltip, the provider's label (`TranscriptStatus.labelHelp`).
  var statusHelp: String? = nil

  static let statusLines = 1
  static let pasteLines = 2

  var body: some View {
    if let startsOn {
      Text(startsOn).lineLimit(Self.statusLines).truncationMode(.middle)
        .font(.caption).foregroundStyle(.tertiary)
        .help(statusHelp ?? "")
    } else if chain != nil || contextPercent != nil || cacheExpiresAt != nil {
      // Hidden: the ring is drawn once, no timeline, so the footer keeps its height and a
      // show doesn't jump (the live one takes over at once).
      ComposerStatusView(
        chain: chain, chainHelp: statusHelp ?? "", contextPercent: contextPercent,
        contextEstimate: contextEstimate, cacheExpiresAt: cacheExpiresAt, live: paneShown)
    }
    if let pasteNote {
      Text(pasteNote).font(.caption).foregroundStyle(.secondary).lineLimit(Self.pasteLines)
        .help(pasteNote)
    }
    if let pasteStatus {
      Text(pasteStatus).font(.caption).foregroundStyle(.orange).lineLimit(Self.pasteLines)
        .help(pasteStatus)
    }
  }
}

/// The words on a sending chip (175625).
enum SendingChipWords {
  /// What a chip says beside its text; nil while it is simply sending.
  static func note(for state: MicaTranscript.QueuedSend.State) -> String? {
    switch state {
    case .sending: nil
    case .slow: "sending (slow)"
    case .notSent: "not sent"
    }
  }
}
