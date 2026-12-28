import AppKit
import EditorCore
import MacsShared
import MacsSharedCore
import MacsModel
import MacsTerminal
import MicroProtocol
import Observation

/// The static transcript's document: a flipped view stacking one plain AppKit row per
/// transcript row, at frames the controller sets. Nothing in it is active: every point
/// inside it hits the scroll view itself, so AppKit never walks the rows for a mouse
/// move, a click or a wheel event; it has no tracking areas and no cursor rects (the hand
/// over a link is `StaticLinkPointer`'s).
@MainActor
final class StaticTranscriptDocument: NSView {
  var onMoveToWindow: (() -> Void)?
  /// Before the view leaves its window, while the clip view still shows where it was.
  var onLeaveWindow: (() -> Void)?
  var onEndLiveResize: (() -> Void)?
  /// Its text selection (`StaticSelectionController`): it takes the keyboard only while
  /// there is one, for ⌘C, ⌘A and Escape.
  weak var selection: StaticSelectionController?
  /// The keystroke handed on to the composer, so it is not handed on twice.
  private var handedOn: TimeInterval?
  /// Puts a key back on the app's queue (`handOn`); a test delivers it to the window itself.
  var postEvent: @MainActor (NSEvent) -> Void = { NSApp.postEvent($0, atStart: true) }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    // It draws nothing of its own; the rows are its layer's sublayers.
    layerContentsRedrawPolicy = .never
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not from a nib") }

  // Nonisolated: AppKit asks it of every view on each walk (a transform, a display), and a
  // main-actor getter checks the executor each time.
  nonisolated override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { selection?.hasSelection ?? false }

  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    selection?.responderChanged()
    return became
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    // After the window has moved its first responder on: asked now, it is still this.
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.selection?.responderChanged() }
    }
    return resigned
  }

  @objc func copy(_ sender: Any?) {
    selection?.copy()
  }

  override func selectAll(_ sender: Any?) {
    selection?.selectAll()
  }

  /// Escape: the selection goes, and the composer takes the keyboard back.
  override func cancelOperation(_ sender: Any?) {
    selection?.clear()
    selection?.onClick?()
  }

  /// A key that types goes to the composer (which takes the keyboard, and gets the key once
  /// it has it: `handOn`); Escape clears; the scroll keys and the rest go on up the chain to
  /// the scroll view.
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      cancelOperation(nil)
      return
    }
    let modifiers = event.modifierFlags.intersection([.command, .control])
    if modifiers.isEmpty, handedOn != event.timestamp, let characters = event.characters,
      let scalar = characters.unicodeScalars.first, !(0xF700...0xF8FF).contains(scalar.value)
    {
      handedOn = event.timestamp
      selection?.onClick?()
      handOn(event)
      return
    }
    super.keyDown(with: event)
  }

  /// Puts the key back on the queue once the keyboard has left this view: the composer takes
  /// it through SwiftUI's focus state, a turn or more later, and a key posted before then
  /// would land here again and be lost. After `tries` it is posted anyway.
  private func handOn(_ event: NSEvent, tries: Int = 25) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        if self.window?.firstResponder === self, tries > 0 {
          self.handOn(event, tries: tries - 1)
        } else {
          self.postEvent(event)
        }
      }
    }
  }

  /// The scroll view, for every point inside the document; `point` is in the superview's
  /// (the clip view's) coordinates, as `frame` is.
  override func hitTest(_ point: NSPoint) -> NSView? {
    frame.contains(point) ? enclosingScrollView : nil
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil, window != nil { onLeaveWindow?() }
    super.viewWillMove(toWindow: newWindow)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { onMoveToWindow?() }
  }

  override func viewDidEndLiveResize() {
    super.viewDidEndLiveResize()
    onEndLiveResize?()
  }
}

extension StaticTranscriptDocument: NSMenuItemValidation {
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(copy(_:)), #selector(selectAll(_:)): selection?.hasSelection ?? false
    default: true
    }
  }
}

/// What runs the transcript (the only one since macs-5, 23 Nov): every row
/// built once as a plain AppKit view and kept for the whole scrollback, stacked in a
/// flipped document (`StaticTranscriptStack`), and the scroll view following the end.
///
/// - **Every row is a view, always:** no reuse, no recycling, no lazy building, no cap
///   (`PaneRowCap` lifts the transcript's own cap under the flag).
/// - **Only the rows near the viewport are in the view tree** (`mount`): the rows in view
///   and `mountMargin` viewports each side are the document's subviews; the rest are kept,
///   laid out and placed, but detached, so AppKit's walks of the tree (display, transforms,
///   tracking areas) scale with the screen, not the scrollback (the human's scroll sample, 21
///   Nov: `_recursiveTickleNeedsDisplay` over every row, each display cycle). An entry whose content
///   changes in place (a tool's result, a shell's output) is built again, and so is one
///   whose rows changed (`TranscriptRows`, scopekit's one set of choices: a call's network
///   reports, a compaction's figures) or whose row reads something beside them that changed
///   (`StaticRowFactory.Inputs`: the viewer links offered); the streaming reply and the
///   working line are the rows updated in place.
/// - **It reads the transcript itself** (`withObservationTracking`): the rows, what the
///   rows read beside their entries, and the working line's live state, each watched
///   apart, each change applied on the next run-loop turn.
/// - **Following** is the AppKit list's (`TranscriptListGeometry`): while following, every
///   change ends with the viewport at the end; only the human's own movement (the wheel, a live
///   scroll, a scroll key) changes whether it follows. His own send follows. A
///   `focusRequest` (an agent switch) pins a following transcript.
/// - **Held, it stays put by anchor:** a row and the viewport's distance below its top,
///   restored after every change; saved when the pane is hidden or the view leaves its
///   window, and restored when it is back.
/// - **A width change lays every row out again:** at the end of a live resize, or a short
///   moment after the last change of a divider's drag; meanwhile the rows keep their width.
/// - **A hidden pane does no view work:** nothing is applied until it is shown.
@MainActor
final class StaticTranscriptController: NSObject {
  let scrollView: TranscriptScrollView
  let document: StaticTranscriptDocument
  /// Selecting and copying the rows' text with the mouse.
  let selection: StaticSelectionController

  private let pane: ProtocolPane
  /// The last link menu's builder: its items hold their target weakly, so it lives here
  /// while the menu shows.
  private var linkMenus: RowMenuBuilder?
  /// What carries out a link's action: the system's, or a test's.
  var linkOpener = LinkOpener.system
  /// The pointing hand over a link (082213).
  private(set) var linkPointer: StaticLinkPointer?

  /// The rows in order, each one's view, and its height at `laidWidth`.
  private var order: [TranscriptRowID] = []
  private var views: [TranscriptRowID: any StaticTranscriptRow] = [:]
  /// The rows that are the document's subviews now, as they were added (a row built again
  /// is a new view, swapped in by `mount`).
  private var mounted: [TranscriptRowID: NSView] = [:]
  /// The rows `mount()` last found near the viewport: a scroll that leaves them the
  /// same has nothing to mount.
  private var lastNear: Range<Int>?
  private var heights: [TranscriptRowID: CGFloat] = [:]
  private var placements: [StaticTranscriptStack.Placement] = []
  /// The entries the rows were built from, their shared rows as drawn (no tooltips), and
  /// what else they read, by id: different rows or inputs are built again.
  private var built: [Int: MicaTranscript.Entry] = [:]
  private var builtRows: [Int: [TranscriptRow]] = [:]
  private var builtInputs: [Int: StaticRowFactory.Inputs] = [:]
  /// Each entry's shared rows at the last apply, tooltips included (a turn's usage lands
  /// on its last row without building it again): what the menu's greyed lines read.
  private var entryRows: [Int: [TranscriptRow]] = [:]
  /// Whether each row starts and ends with a line, for the stack's gaps.
  private var edges: [TranscriptRowID: StaticTranscriptStack.Edges] = [:]
  /// The compaction summary a click opened, while it shows.
  private var summaryPopover: NSPopover?
  /// The entry whose summary the popover shows.
  private var summaryEntry: Int?
  /// Something an entry's row reads beside its entry changed: the next apply checks every
  /// row's inputs (`StaticRowFactory.inputs`).
  private var inputsChanged = false
  /// The call whose chip is marked (`ToolCallsPick.markedEntry`), found once per apply.
  private var markedCall: Int?
  /// The working row is marked: the panel shows Model Output (094509).
  private var markedWorking = false
  /// How many header clicks of the panel this has answered (`ToolCallsPick.scrollBackRequests`).
  private var answeredScrollBacks = 0
  /// The call whose chip the pointer is over.
  private var hoveredCall: Int?
  /// The cards of shown text closed by a click on their header, by entry id; every other
  /// starts open (`StaticRowFactory.Inputs.shownExpanded`).
  private var collapsedShown: Set<Int> = []
  private var entries: [MicaTranscript.Entry] = []
  private var streamingText: String?
  /// The width every row was last laid out at, together.
  private var laidWidth: CGFloat = 0
  /// Each row's own width: during a resize the rows in view are laid out at the new width
  /// and the rest keep theirs until it settles.
  private var widths: [TranscriptRowID: CGFloat] = [:]
  /// The rows that run on past their width (an answer's code block, table or long path with
  /// Wrap Lines off, `StaticTranscriptRow.extent`): how wide each is. Only those are kept, so
  /// the widest is quick to find; the document is that wide, and scrolls sideways.
  private var extents: [TranscriptRowID: CGFloat] = [:]
  /// A width change some rows have not taken yet: set by `widthChanged`, cleared by the
  /// full relayout.
  private var relayoutPending = false
  /// Which width change the pending layout is for: a later change supersedes it.
  private var widthGeneration = 0

  private(set) var isFollowing = true
  /// Held or following, and the last entry's id when it was held (for the capsule's count).
  var onFollowChange: ((_ isHeld: Bool, _ heldAfter: Int?) -> Void)?

  /// Above zero while the controller itself moves the viewport or changes the document.
  private var ownMoves = 0
  private var isLiveScrolling = false
  private var lastUserEvent: TimeInterval?
  private var isStarted = false
  private var hasApplied = false
  /// Whether the transcript was working at the last apply: its turn ends when that falls.
  private var wasWorking = false
  /// The latest tool row's entry id, found once per `apply()` (140642).
  private var latestToolID: Int?
  /// `paneShown`: false, nothing is applied.
  private var isShown = true
  /// The working cog's side, the rows' cog at the sidebar's icon size (`setCogSide`).
  /// The working cog's side, from the pane (item 131522); read by tests.
  private(set) var cogSide = StaticWorkingRow.mediumCogSide
  /// Where a held transcript was when the pane was hidden or the view left its window.
  private var savedAnchor: TranscriptListGeometry.Anchor?
  /// The saved anchor restored on return, put back once more on the next turn.
  private var pendingRestore: TranscriptListGeometry.Anchor?
  /// Where the places are remembered and the reveals wait (`TranscriptPlaces`).
  let places: TranscriptPlaces
  /// This conversation's key there; nil for a pane with none (a test's, a shell's).
  private let placeKey: PlaceKey?
  /// The place remembered for this conversation, found once the transcript holds timed
  /// entries and isn't replaying; dropped by his own scroll, and by a reveal.
  private var pendingPlace: TranscriptPlace?
  /// The last entry he had seen as the transcript was held: where the "N new" count starts.
  private var heldAfterID: Int?
  /// The call being shown (`CallReveal`), until it is found or given up.
  private var pendingReveal: CallReveal?
  /// Whether the agent's Tool Calls tab opens at the call once the reveal finds it (the
  /// Auditor's "Show in Tool Calls", design 133730; `ProtocolPane.showCallDetails`).
  private var revealOpensToolCalls = false
  /// The plain-text mode is in front: a reveal only opens the transcript.
  var isTextMode = false
  /// The note when a call can't be reached, for the view to show and fade.
  var onNote: ((String) -> Void)?
  /// The row last flashed by a reveal: for tests.
  private(set) var flashedRow: TranscriptRowID?
  /// The `focusRequest` last acted on.
  private var seenFocusRequest: Int
  /// The approval this view has followed (`followOpenApproval`); nil once the gate leaves
  /// it, and at init, so a rebuilt view follows the one open.
  private var followedApproval: MicaTranscript.Gate?
  /// Where the context menu's items put their text: the general pasteboard,
  /// or a private one in a test.
  var pasteboard: NSPasteboard = .general
  /// What a plain press with selection on landed on (its row, and what a click there does):
  /// the release acts on it only if it is still under the pointer, as a row trimmed from the
  /// top, or a row built again, moves the rest while the button is down.
  private var pressed: (row: TranscriptRowID, target: StaticClickTarget)?
  /// How long after a width change outside a live resize (a divider's drag) the rows are
  /// laid out again, unless the width changes again first.
  static let widthSettle: TimeInterval = 0.12
  /// Viewports each side of the view whose rows are mounted; a mounted row is detached
  /// only beyond `unmountMargin`, so a short scroll back and forth churns nothing.
  static let mountMargin: CGFloat = 1
  static let unmountMargin: CGFloat = 2

  /// Every row's view in order, mounted or not: for tests.
  var rowsInOrder: [any StaticTranscriptRow] { order.compactMap { views[$0] } }
  /// The summary popover showing now: for tests.
  var shownSummary: NSPopover? { summaryPopover }

  init(pane: ProtocolPane, places: TranscriptPlaces = .shared) {
    self.pane = pane
    self.places = places
    let key = pane.layoutKey?().map(TranscriptPlaces.key)
    placeKey = key
    pendingPlace = key.flatMap { places.memory.place(for: $0) }
    seenFocusRequest = pane.transcript.focusRequest
    // The pick outlives this controller: clicks made before it existed are not new.
    answeredScrollBacks = pane.toolCallsPick.scrollBackRequests
    scrollView = TranscriptScrollView()
    document = StaticTranscriptDocument(frame: .zero)
    selection = StaticSelectionController(document: document)
    super.init()
    build()
  }

  private var transcript: MicaTranscript { pane.transcript }
  private var clip: NSClipView { scrollView.contentView }
  private var rowWidth: CGFloat {
    document.window == nil ? 0 : StaticTranscriptStack.rowWidth(
        paneWidth: clip.bounds.width, indent: StaticTranscriptStyle.columnPadding)
  }

  // MARK: The views

  private func build() {
    scrollView.documentView = document
    scrollView.hasVerticalScroller = true
    // Shown only while a row runs on past the pane (Wrap Lines off; it autohides).
    scrollView.hasHorizontalScroller = true
    scrollView.autohidesScrollers = true
    // The mockup's flat `columnFill` (020349, design row S1.3; the human chose it over the agent's
    // tint of 073538 and finding 76's stripe), so the gaps between cells are its colour.
    scrollView.drawsBackground = true
    scrollView.backgroundColor = StaticTranscriptStyle.columnFill
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentInsets = NSEdgeInsetsZero
    scrollView.wantsLayer = true
    scrollView.onUserEvent = { [weak self] in
      self?.lastUserEvent = ProcessInfo.processInfo.systemUptime
    }
    // A click on the transcript gives the pane's composer the keyboard: nothing in the
    // transcript takes it, so without this a click here left it in the navigator, and every
    // navigator click after it kept it there (backlog 20261121074658; the explorer's focus
    // modes, `SidebarClickFocus`: a click on the transcript ends explorer-active).
    scrollView.onClick = { [weak self] in self?.transcript.requestFocus() }
    // With selection on, a press is the selection's; a plain click still ends in `onClick`.
    selection.source = self
    // Text is selected in the detail panel, never in the transcript (113518): a press is a click.
    selection.isEnabled = { false }
    selection.onClick = { [weak self] in self?.transcript.requestFocus() }
    selection.onUserEvent = { [weak self] in self?.scrollView.onUserEvent?() }
    document.selection = selection
    // A plain click acts on what is under it (a link, a tool row's title line): at the
    // release with selection on, so a drag is never a click, and only on what the press
    // landed on; at the press with it off.
    selection.onPress = { [weak self] point in self?.press(at: point) }
    selection.onPlainClick = { [weak self] point in self?.release(at: point) }
    scrollView.onMouseDown = { [weak self] event in
      guard let self else { return false }
      if selection.handleMouseDown(event) { return true }
      if event.clickCount == 1 {
        click(at: document.convert(event.locationInWindow, from: nil))
      }
      return false
    }
    scrollView.onMenu = { [weak self] event in
      guard let self else { return nil }
      return menu(at: document.convert(event.locationInWindow, from: nil))
    }
    // The hand over every entry and the gaps between them, the arrow elsewhere (020349).
    linkPointer = StaticLinkPointer(
      scrollView: scrollView, document: document,
      isEntry: { [weak self] point in self?.pointsHand(at: point) ?? false },
      hoverContent: { [weak self] point in self?.hoverContent(at: point) },
      onPointer: { [weak self] point in self?.pointerMoved(to: point) })
    document.onMoveToWindow = { [weak self] in self?.movedToWindow() }
    document.onLeaveWindow = { [weak self] in self?.leavingWindow() }
    document.onEndLiveResize = { [weak self] in self?.liveResizeEnded() }

    clip.postsBoundsChangedNotifications = true
    clip.postsFrameChangedNotifications = true
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(clipBoundsChanged(_:)),
      name: NSView.boundsDidChangeNotification, object: clip)
    center.addObserver(
      self, selector: #selector(clipFrameChanged(_:)), name: NSView.frameDidChangeNotification,
      object: clip)
    center.addObserver(
      self, selector: #selector(liveScrollStarted(_:)),
      name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
    center.addObserver(
      self, selector: #selector(liveScrollEnded(_:)),
      name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
  }

  /// Shows the transcript as it is and starts watching it. Once.
  func start() {
    guard !isStarted else { return }
    isStarted = true
    apply()
    observe()
    observeInputs()
    observeWorking()
    observeArrival()
    observeGate()
  }

  // MARK: The transcript

  /// Watches what decides the rows: the entries, the streaming text and the working row.
  /// `onChange` comes before the change, so it only asks for a main-queue turn; that turn
  /// reads, applies and watches again.
  private func observe() {
    withObservationTracking {
      _ = transcript.entries
      _ = transcript.streamingText
      _ = transcript.isWorking
      _ = transcript.focusRequest
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.apply()
          self.focusRequested()
          self.placeOnArrival()
          self.observe()
        }
      }
    }
  }

  /// Watches what the entries' rows read beside their entries (`StaticRowFactory.inputs`):
  /// a change marks every row's inputs to be checked at the next apply.
  private func observeInputs() {
    withObservationTracking {
      _ = transcript.shellRuns
      // The dictionary, not `network(forEntry:)`.
      _ = transcript.network as [Int: CallNetwork]
      _ = transcript.compactions
      // The waiting call's outline and question mark follow the approval gate.
      _ = transcript.gate
      _ = transcript.omittedNoteID
      _ = transcript.canLoadEarlier
      _ = pane.viewerLinks?.offered()
      _ = pane.viewerLinks?.editorsOffered()
      _ = pane.renderedWraps
      _ = pane.unsent.rows
      _ = pane.toolCallsPick.entry
      _ = pane.toolCallsPick.onScreen
      _ = pane.toolCallsPick.modelOutput
      _ = pane.toolCallsPick.scrollBackRequests
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.inputsChanged = true
          self.apply()
          self.answerScrollBack()
          self.observeInputs()
        }
      }
    }
  }

  /// A click on the panel's band (its header until 020349): the marked cell scrolls back into view when it is out of
  /// view (113518).
  private func answerScrollBack() {
    guard pane.toolCallsPick.hasRequests(after: answeredScrollBacks) else { return }
    answeredScrollBacks = pane.toolCallsPick.scrollBackRequests
    if let markedCall, !isInView(entry: markedCall) {
      reveal(entry: markedCall)
    } else if markedWorking, views[.working] != nil, !isInView(row: .working) {
      // The working row is the last row: scrolling back to it is jumping to the live end.
      follow()
    }
  }

  /// Whether the entry's row is on screen now: all of it, or, for a row taller than the
  /// viewport, any of it. A cell already in view is not moved by a header click (162410's
  /// design, edge cases).
  private func isInView(entry entryID: Int) -> Bool { isInView(row: .entry(entryID)) }

  private func isInView(row: TranscriptRowID) -> Bool {
    guard let index = order.firstIndex(of: row), placements.count == order.count
    else { return false }
    let place = placements[index]
    let visible = clip.bounds
    if place.height > visible.height {
      return place.bottom > visible.minY && place.top < visible.maxY
    }
    return place.top >= visible.minY && place.bottom <= visible.maxY
  }

  /// Watches the working line's live state: it is updated in place, never rebuilt.
  private func observeWorking() {
    withObservationTracking {
      _ = transcript.activity
      _ = transcript.dotTimes
      _ = transcript.banked
      _ = transcript.streamingRate
      _ = transcript.toolStartedAt
      _ = pane.openCall?()
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.updateWorking()
          self.observeWorking()
        }
      }
    }
  }

  /// Watches what a remembered place and a reveal wait for: a call to show, the replay
  /// and a load of earlier entries ending, the session starting.
  private func observeArrival() {
    withObservationTracking {
      if let placeKey { _ = places.hasReveal(for: placeKey) }
      _ = transcript.isReplaying
      _ = transcript.isLoadingEarlier
      _ = transcript.isRunning
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.placeOnArrival()
          self.observeArrival()
        }
      }
    }
  }

  /// Watches the gate: an approval opening brings its call into view.
  private func observeGate() {
    withObservationTracking {
      _ = transcript.gate
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          if case .approve? = self.transcript.gate {} else { self.followedApproval = nil }
          self.followOpenApproval()
          self.observeGate()
        }
      }
    }
  }

  /// The first time the view is shown with an approval open, it goes to the end and
  /// follows, scrolled up or not: the call's row ends the transcript, just above the card
  /// (fx-agents-arch `2026-12-05-approval-order-design.md`). What would pull it back up
  /// goes: a saved anchor, a restore to come, a remembered place, a reveal. Only an
  /// approval: a question (`.reply`) leaves a held transcript where it is. Once followed,
  /// he may scroll up again; nothing pulls him back until the next approval. Show the Call
  /// is his request, so a call waiting to be shown wins: the approval counts as followed,
  /// and nothing moves (arch, 5 Dec).
  private func followOpenApproval() {
    guard let gate = transcript.gate, case .approve = gate, gate != followedApproval,
      hasApplied, isShown, document.window != nil
    else { return }
    followedApproval = gate
    if pendingReveal != nil || placeKey.map({ places.hasReveal(for: $0) }) == true { return }
    savedAnchor = nil
    pendingRestore = nil
    pendingPlace = nil
    follow()
    // Once more after the layout that gives the clip view its size.
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.isFollowing, self.isShown, self.document.window != nil else { return }
        self.pin()
      }
    }
  }

  /// The working line takes the transcript's state now (and stops its arc while hidden).
  private func updateWorking() {
    guard let row = views[.working] as? StaticWorkingRow else { return }
    row.update(
      working: transcript.activity == .working, dotTimes: transcript.dotTimes,
      banked: transcript.banked, rate: transcript.streamingRate, shown: isShown,
      toolStartedAt: transcript.toolStartedAt, openCall: pane.openCall?())
  }

  /// An embed bump (a sidebar selection, a switch back): a following transcript lands at
  /// the live end; a held one stays where he left it.
  private func focusRequested() {
    let request = transcript.focusRequest
    guard request != seenFocusRequest else { return }
    seenFocusRequest = request
    guard isFollowing, isShown, document.window != nil else { return }
    pin()
  }

  /// `paneShown`, from the representable. Hidden, the rows stay as they are; shown again,
  /// it applies once, then pins or restores the anchor saved on hiding.
  func setShown(_ shown: Bool) {
    guard shown != isShown else { return }
    isShown = shown
    updateWorking()
    guard shown else {
      closeSummary()
      if !isFollowing, savedAnchor == nil, document.window != nil { savedAnchor = currentAnchor() }
      return
    }
    guard document.window != nil else { return }
    apply()
    finishPendingWidth()
    land()
  }

  /// The rows' cog size, from the pane, when the sidebar's icon size changes (item 131522):
  /// the working row takes it and is laid out again, and the rows below it move; a held
  /// transcript keeps its place, a following one stays at the live end.
  func setCogSide(_ side: CGFloat) {
    guard side != cogSide else { return }
    cogSide = side
    guard let row = views[.working] as? StaticWorkingRow, row.setCogSide(side),
      let index = order.firstIndex(of: .working)
    else { return }
    let onScreen = isShown && hasApplied && document.window != nil
    let anchor = onScreen && !isFollowing ? currentAnchor() : nil
    lay(.working, width: widths[.working] ?? laidWidth)
    // Hidden but in its window, the document's height still changes: inside `moving`, so a
    // clip view clamped by it never reads as the user scrolling.
    guard onScreen else {
      moving { restack(from: index) }
      return
    }
    moving {
      restack(from: index)
      settle(anchor)
      mount()
    }
  }

  /// Makes the document show the transcript as it is now. Nothing is built before the
  /// document has a width; the first width applies (`widthChanged`).
  private func apply() {
    // New and rebuilt rows take the current width; during a resize (`resizing`) the rest
    // are left to the width change's own layout.
    let width = rowWidth
    guard width > 0, isShown else { return }
    let resizing = scrollView.inLiveResize || relayoutPending
    let newEntries = transcript.entries
    let text = transcript.streamingText
    let working = transcript.isWorking
    let turnEnded = wasWorking && !working
    wasWorking = working
    let tail = order.suffix(2)
    // A streaming delta: the same entries (one storage, so `==` is a pointer check), the
    // same tail rows and the same width; only the streaming row changes.
    if hasApplied, !inputsChanged, newEntries == entries,
      (text != nil) == tail.contains(.streaming), working == tail.contains(.working),
      width == laidWidth || resizing
    {
      if text != streamingText { streamed(text ?? "") }
      return
    }
    // The turn ended (085313): an agent often links a file it writes later in the same
    // turn, so each row that drew a link red is built again, and looks the file up once more.
    if turnEnded {
      for case .entry(let entryID) in views.keys
      where (views[.entry(entryID)] as? StaticEntryRow)?.linkCheck?.foundMissing == true {
        builtInputs[entryID] = nil
      }
    }
    // A width that changed while the pane was hidden or out of its window: every row is
    // laid out again at the width it will be shown at.
    let isNewWidth = width != laidWidth && !resizing
    if isNewWidth {
      laidWidth = width
      for id in views.keys where widths[id] != width { lay(id, width: width) }
    }
    hasApplied = true
    inputsChanged = false
    WorkCounts.applyRuns += 1
    markedCall = pane.toolCallsPick.markedEntry(in: transcript)
    markedWorking = pane.toolCallsPick.markedWorking
    (views[.working] as? StaticWorkingRow)?.isMarked = markedWorking
    // Once the rows are laid out, the panel's arrow points at the marked cell.
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.updateArrow() }
    }
    let new = TranscriptRowID.rows(
      entries: newEntries.map(\.id), streaming: text != nil, working: working)
    let old = order
    // His own send or decision follows, wherever he had scrolled to (the iMessage rule);
    // rows inserted at the front are Show Earlier's replay.
    if case .update(let update) = TranscriptListDiff.classify(old: old, new: new),
      let last = newEntries.indices.last,
      update.inserted.dropFirst(update.insertedAtFront).contains(last)
    {
      switch newEntries[last].content {
      case .submission, .decision, .editorContext: setFollowing(true)
      default: break
      }
    }
    let anchor = isFollowing ? nil : (takeSaved() ?? currentAnchor(staying: Set(new)))

    let kept = Set(new)
    for id in old where !kept.contains(id) { remove(id) }
    // scopekit's rows for every entry (one pass: a turn's usage, a new day and a folded
    // divider read the entries around them), each entry's own built or kept below.
    entryRows = StaticSharedRows.folded(
      StaticSharedRows.grouped(TranscriptRows.rows(of: transcript)), entries: newEntries)
    // The first row whose place may have moved: the first that differs from before, or
    // whose view was built again.
    var firstChanged = new.count
    // Once per pass, not once per row (140642): the latest tool row's id.
    latestToolID = newEntries.last(where: { if case .tool = $0.content { true } else { false } })?.id
    for (index, id) in new.enumerated() {
      let rebuilt: Bool
      switch id {
      case .entry(let entryID):
        rebuilt = ensureEntry(newEntries[index], at: index, id: entryID, width: width)
      case .streaming:
        rebuilt = ensureStreaming(text ?? "", width: width)
      case .working:
        rebuilt = ensureWorking(width: width)
      }
      if firstChanged == new.count, rebuilt || index >= old.count || old[index] != id {
        firstChanged = index
      }
    }
    if isNewWidth { firstChanged = 0 }
    entries = newEntries
    streamingText = text
    order = new
    moving {
      restack(from: firstChanged)
      settle(anchor)
      mount()
    }
  }

  /// The streaming row's text changed: it is laid out again, and the rows below it move
  /// when its height changed.
  private func streamed(_ text: String) {
    streamingText = text
    guard let index = order.firstIndex(of: .streaming),
      let row = views[.streaming] as? any StaticTranscriptStreamingRow
    else { return }
    let anchor = isFollowing ? nil : currentAnchor()
    let height = row.update(text: text)
    row.needsDisplay = true
    let changed = abs((heights[.streaming] ?? 0) - height) > 0.5
    heights[.streaming] = height
    guard changed else { return }
    moving {
      restack(from: index)
      settle(anchor)
      mount()
    }
  }

  // MARK: Rows

  /// An entry's row, built if it is new, or its rows or inputs changed. True when built.
  private func ensureEntry(_ entry: MicaTranscript.Entry, at index: Int, id entryID: Int, width: CGFloat) -> Bool {
    let id = TranscriptRowID.entry(entryID)
    var inputs = StaticRowFactory.inputs(for: entry, at: index, in: pane)
    inputs.shownExpanded = !collapsedShown.contains(entryID)
    inputs.selectedCall = markedCall == entryID
    inputs.hoveredCall = hoveredCall == entryID
    inputs.callResult = callResult(for: entry)
    let rows = (entryRows[entryID] ?? []).map(\.drawn)
    built[entryID] = entry
    if views[id] != nil, builtRows[entryID] == rows, builtInputs[entryID] == inputs { return false }
    views[id]?.removeFromSuperview()
    let row = StaticRowFactory.row(for: entry, rows: rows, inputs: inputs, in: pane)
    install(row, as: id, width: width)
    edges[id] = StaticTranscriptStack.Edges(leadsWithLine: row.leadsWithLine, endsWithLine: row.endsWithLine)
    builtRows[entryID] = rows
    builtInputs[entryID] = inputs
    return true
  }

  private func ensureStreaming(_ text: String, width: CGFloat) -> Bool {
    if let row = views[.streaming] as? any StaticTranscriptStreamingRow {
      guard text != streamingText else { return false }
      let height = row.update(text: text)
      row.needsDisplay = true
      // Laid out again only at a new width; else `update` measured it.
      if widths[.streaming] == width {
        heights[.streaming] = height
      } else {
        lay(.streaming, width: width)
      }
      return true
    }
    views[.streaming]?.removeFromSuperview()
    install(StaticRowFactory.streaming(text: text), as: .streaming, width: width)
    return true
  }

  private func ensureWorking(width: CGFloat) -> Bool {
    guard views[.working] == nil else { return false }
    let row = StaticRowFactory.working(
      in: transcript, shown: isShown, cogSide: cogSide, openCall: pane.openCall?())
    row.isMarked = pane.toolCallsPick.markedWorking
    install(row, as: .working, width: width)
    return true
  }

  private func install(_ row: any StaticTranscriptRow, as id: TranscriptRowID, width: CGFloat) {
    closeSummary(of: id)
    let height = row.layout(forWidth: width)
    heights[id] = height
    widths[id] = width
    views[id] = row
    noteExtent(of: id, width: width)
    // Placed by `restack`, and mounted by `mount` if it is near the viewport.
    row.frame = NSRect(x: StaticTranscriptStyle.columnPadding, y: 0, width: rowFrameWidth(id, width), height: height)
  }

  private func remove(_ id: TranscriptRowID) {
    closeSummary(of: id)
    selection.rowRemoved(id)
    views[id]?.removeFromSuperview()
    mounted[id]?.removeFromSuperview()
    mounted[id] = nil
    views[id] = nil
    heights[id] = nil
    widths[id] = nil
    extents[id] = nil
    edges[id] = nil
    if case .entry(let entryID) = id {
      built[entryID] = nil
      builtRows[entryID] = nil
      builtInputs[entryID] = nil
    }
  }

  /// Puts the rows at their places from `index` down (the rows above have not moved), and
  /// the document at its height.
  private func restack(from index: Int) {
    let heightsInOrder = order.map { heights[$0] ?? 0 }
    let edgesInOrder = order.map { edges[$0] ?? .plain }
    let stacked = StaticTranscriptStack.replace(
      placements, heights: heightsInOrder, from: index, edges: edgesInOrder,
      gap: StaticTranscriptStyle.entryGap, lineGap: StaticTranscriptStyle.entryGap,
      padding: StaticTranscriptStyle.columnPadding)
    placements = stacked.placements
    for row in min(index, order.count)..<order.count {
      setFrame(of: row, width: widths[order[row]] ?? laidWidth)
    }
    let size = NSSize(width: documentWidth, height: stacked.height)
    if document.frame.size != size { document.setFrameSize(size) }
    // A reveal that found its call before the layout caught up tries again, on the next
    // turn (never from inside the layout).
    if pendingReveal != nil, placements.count == order.count {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.placeOnArrival() }
      }
    }
  }

  private func setFrame(of row: Int, width: CGFloat) {
    guard let view = views[order[row]] else { return }
    let place = placements[row]
    let frame = NSRect(
      x: StaticTranscriptStyle.columnPadding, y: place.top, width: rowFrameWidth(order[row], width), height: place.height)
    if view.frame != frame {
      // A row's layer is drawn once; a new size is drawn again.
      if view.frame.size != frame.size { view.needsDisplay = true }
      view.frame = frame
    }
    let hidden = place.height <= 0
    if view.isHidden != hidden { view.isHidden = hidden }
  }

  /// Makes the document's subviews the rows near the viewport: every row within
  /// `mountMargin` viewports of it is added (or swapped in, when built again), and every
  /// mounted row beyond `unmountMargin`, or no longer the row's view, is detached.
  /// A scroll (`scrolled`) that finds the same rows near returns at once; every other
  /// call checks every mounted row, since a rebuild swaps views.
  private func mount(scrolled: Bool = false) {
    guard placements.count == order.count else { return }
    let top = clip.bounds.minY
    let bottom = clip.bounds.maxY
    let height = clip.bounds.height
    let near = StaticTranscriptStack.rows(
      placements, from: top - height * Self.mountMargin, to: bottom + height * Self.mountMargin)
    if scrolled, near == lastNear { return }
    lastNear = near
    let keep = StaticTranscriptStack.rows(
      placements, from: top - height * Self.unmountMargin,
      to: bottom + height * Self.unmountMargin)
    var kept: Set<TranscriptRowID> = []
    for row in keep { kept.insert(order[row]) }
    for (id, view) in mounted where !kept.contains(id) || views[id] !== view {
      view.removeFromSuperview()
      mounted[id] = nil
    }
    for row in near {
      let id = order[row]
      guard mounted[id] == nil, let view = views[id] else { continue }
      document.addSubview(view)
      mounted[id] = view
    }
    selection.updateOverlay()
  }

  /// A row laid out again at `width`.
  private func lay(_ id: TranscriptRowID, width: CGFloat) {
    heights[id] = views[id]?.layout(forWidth: width) ?? 0
    widths[id] = width
    noteExtent(of: id, width: width)
  }

  /// Keeps how far a row just laid out at `width` runs on past it, if it does.
  private func noteExtent(of id: TranscriptRowID, width: CGFloat) {
    let extent = views[id]?.extent ?? 0
    extents[id] = extent > width ? extent : nil
  }

  /// A row's frame: its width, or wider when it runs on past it.
  private func rowFrameWidth(_ id: TranscriptRowID, _ width: CGFloat) -> CGFloat {
    max(width, extents[id] ?? 0)
  }

  /// The document's width: the pane's, or as wide as the widest row that runs on past it,
  /// with the same margin each side.
  private var documentWidth: CGFloat {
    let paneWidth = clip.bounds.width
    guard let widest = extents.values.max() else { return paneWidth }
    return max(paneWidth, widest + 2 * StaticTranscriptStyle.columnPadding)
  }

  // MARK: Width

  /// The clip view changed size: the document takes its width at once, and the rows in
  /// view (and a viewport's margin each side) at once too; every other row is laid out at
  /// the end of a live resize, or `widthSettle` after the last change.
  private func widthChanged() {
    let width = rowWidth
    guard width > 0 else { return }
    guard hasApplied else {
      if isStarted { apply() }
      return
    }
    let paneWidth = documentWidth
    if document.frame.width != paneWidth {
      moving { document.setFrameSize(NSSize(width: paneWidth, height: document.frame.height)) }
    }
    // A drag back to the width every row has needs nothing; one back to `laidWidth` after
    // rows in view took another width lays out just those.
    guard width != laidWidth || relayoutPending else { return }
    relayoutPending = true
    widthGeneration += 1
    relayout(inViewOnly: true)
    guard !scrollView.inLiveResize else { return }
    let generation = widthGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.widthSettle) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.widthGeneration == generation else { return }
        self.relayout(inViewOnly: false)
      }
    }
  }

  private func liveResizeEnded() {
    guard hasApplied, relayoutPending else { return }
    widthGeneration += 1
    relayout(inViewOnly: false)
  }

  /// Back in view with a width change not yet taken by every row (it came while hidden):
  /// taken now, unless a live resize is still running.
  private func finishPendingWidth() {
    guard relayoutPending, !scrollView.inLiveResize else { return }
    widthGeneration += 1
    relayout(inViewOnly: false)
  }

  /// The rows at another width laid out again at the current one: those in view and a
  /// viewport's margin each side (`inViewOnly`, during a resize), or every one, which ends
  /// the pending width change. Only the rows whose width differs are laid out.
  private func relayout(inViewOnly: Bool) {
    let width = rowWidth
    guard width > 0, isShown, hasApplied else { return }
    let anchor = isFollowing ? nil : currentAnchor()
    let range: Range<Int>
    if inViewOnly, placements.count == order.count {
      let margin = clip.bounds.height
      range = StaticTranscriptStack.rows(
        placements, from: clip.bounds.minY - margin, to: clip.bounds.maxY + margin)
    } else {
      range = order.indices
    }
    selection.widthChanged()
    var first: Int?
    for row in range where widths[order[row]] != width {
      lay(order[row], width: width)
      if first == nil { first = row }
    }
    if !inViewOnly {
      laidWidth = width
      relayoutPending = false
    }
    guard let first else { return }
    moving {
      restack(from: first)
      settle(anchor)
      mount()
    }
  }

  /// The document came into a window (or left one). Out of a window it has no width, so a
  /// change to the transcript then was not applied: apply it now.
  private func movedToWindow() {
    widthChanged()
    guard isStarted else { return }
    apply()
    finishPendingWidth()
    land()
  }

  /// Shown or back in a window: a held transcript goes back to its saved place, and a
  /// following one to its end, now and once more on the next turn, after the layout that
  /// gives the clip view its size.
  private func land() {
    defer { placeOnArrival() }
    restoreSaved()
    guard isFollowing, isShown, document.window != nil else { return }
    pin()
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.isFollowing, self.isShown, self.document.window != nil else { return }
        self.pin()
      }
    }
  }

  /// The view is leaving its window: AppKit resets the clip view next, so a held
  /// transcript's place is saved now.
  private func leavingWindow() {
    closeSummary()
    linkPointer?.reset()
    guard isShown, !isFollowing, savedAnchor == nil else { return }
    savedAnchor = currentAnchor()
  }

  /// The saved place, once.
  private func takeSaved() -> TranscriptListGeometry.Anchor? {
    defer { savedAnchor = nil }
    if let savedAnchor { pendingRestore = savedAnchor }
    return savedAnchor
  }

  /// Back in a window or shown: a held transcript goes back to its saved place, now and
  /// once more on the next turn, after the layout that gives the clip view its size.
  private func restoreSaved() {
    if let saved = takeSaved() { moving { settle(saved) } }
    guard pendingRestore != nil else { return }
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self, let anchor = self.pendingRestore else { return }
        self.pendingRestore = nil
        guard !self.isFollowing, self.document.window != nil else { return }
        self.moving { self.settle(anchor) }
      }
    }
  }

  // MARK: Remembered places and reveals

  /// The note when the call a reveal looks for can't be reached.
  static let unreachableNote = "That call is earlier than this transcript holds"
  /// How long a revealed row's highlight takes to fade.
  static let flashDuration: TimeInterval = 1.5

  /// Saves where the transcript is for its conversation, as its pane is torn down
  /// (`TranscriptContainerView.tearDown`). A remembered place not yet found again is kept
  /// as it was, and a transcript never laid out saves nothing.
  func savePlace() {
    guard let placeKey, pendingPlace == nil, hasApplied else { return }
    places.memory.set(currentPlace(), for: placeKey)
  }

  /// Where the transcript is, as a place to find again: following, or held at the first
  /// visible row (a streaming or working row gives the last entry); nil when a held
  /// transcript's place can't be told.
  func currentPlace() -> TranscriptPlace? {
    if isFollowing { return .following }
    guard let anchor = savedAnchor ?? (document.window != nil ? currentAnchor() : nil)
    else { return nil }
    switch anchor.row {
    case .entry(let id):
      return transcript.place(at: id, offset: Double(max(anchor.offset, 0)), newAfter: heldAfterID)
    case .streaming, .working:
      guard let last = entries.last?.id else { return nil }
      return transcript.place(at: last, newAfter: heldAfterID)
    }
  }

  /// Once there are rows to place: a call waiting to be shown wins; else an open approval
  /// (`followOpenApproval`, which drops the rest), else the remembered place. In the
  /// plain-text mode a waiting call is dropped: the reveal only opened the transcript.
  /// It runs at the end of `land()` too: shown again, or back in its window.
  private func placeOnArrival() {
    followOpenApproval()
    if isTextMode, let placeKey, let link = places.takeReveal(for: placeKey) {
      pendingPlace = nil
      // The text mode can't scroll to the call, but the tab still opens at one it holds.
      if link.toolCalls, let entryID = transcript.entryID(forCall: link.callID) {
        pane.showCallDetails?(entryID)
      }
    }
    guard hasApplied, isShown, document.window != nil else { return }
    if let placeKey, let link = places.takeReveal(for: placeKey) {
      pendingReveal = CallReveal(callID: link.callID)
      revealOpensToolCalls = link.toolCalls
      pendingPlace = nil
    }
    if pendingReveal != nil {
      stepReveal()
    } else {
      takePlace()
    }
  }

  /// The remembered place, found in the transcript once it holds timed entries and isn't
  /// replaying: a held one comes back held, with the "N new" count after the entry saved
  /// for it; one older than the transcript opens at its top, held. The count skips the
  /// replay's end lines straight after that entry: a rebuilt transcript's is stamped when
  /// its replay finished, later than the saved one, so it would read as one new row.
  private func takePlace() {
    guard let place = pendingPlace, !transcript.isReplaying, transcript.entries == entries,
      entries.contains(where: { $0.at != nil })
    else { return }
    pendingPlace = nil
    guard case .held(let entryID, let offset, let after, _) = transcript.resolve(place) else {
      return
    }
    let anchor = TranscriptListGeometry.Anchor(row: .entry(entryID), offset: CGFloat(offset))
    hold(at: anchor, after: Self.pastEndLines(after, in: entries))
  }

  /// `after`, or the last of the replay's end lines straight after it.
  static func pastEndLines(_ after: Int, in entries: [MicaTranscript.Entry]) -> Int {
    guard let index = entries.firstIndex(where: { $0.id == after }) else { return after }
    let ends = entries[(index + 1)...].prefix { $0.content == .historyEnd }
    return ends.last?.id ?? after
  }

  /// The reveal's next step (`CallReveal`): scroll to the call, ask for earlier entries,
  /// wait, or give up with the note. Asked only once the session has started: before it,
  /// an empty transcript would read as one that can't load.
  private func stepReveal() {
    guard var reveal = pendingReveal, transcript.isRunning || !transcript.entries.isEmpty
    else { return }
    let step = reveal.next(in: transcript)
    pendingReveal = reveal
    switch step {
    case .found(let entryID):
      // Not laid out yet: it stays pending, and the next apply's arrival tries again.
      guard transcript.entries == entries, self.reveal(entry: entryID) else { return }
      pendingReveal = nil
      if revealOpensToolCalls { pane.showCallDetails?(entryID) }
    case .loadEarlier(let input):
      pane.sendTranscriptInput(input)
    case .wait:
      break
    case .unreachable:
      pendingReveal = nil
      onNote?(Self.unreachableNote)
    }
  }

  /// Shows the entry's row about a third of the way down, held there (the "N new" count
  /// after the last entry now), and flashes it: the Auditor's "Show in Transcript". False when the
  /// row isn't laid out yet.
  @discardableResult
  func reveal(entry entryID: Int) -> Bool {
    let row = TranscriptRowID.entry(entryID)
    guard let index = order.firstIndex(of: row), placements.count == order.count else {
      return false
    }
    pendingPlace = nil
    hold(
      at: TranscriptListGeometry.Anchor(row: row, offset: -clip.bounds.height / 3),
      after: entries.last?.id)
    flash(placements[index])
    flashedRow = row
    return true
  }

  /// Held at `anchor`, with the "N new" count after `after`: now, and once more on the
  /// next turn, after the layout.
  private func hold(at anchor: TranscriptListGeometry.Anchor, after: Int?) {
    if isFollowing {
      setFollowing(false, after: after)
    } else if heldAfterID != after {
      heldAfterID = after
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.onFollowChange?(true, after) }
      }
    }
    savedAnchor = anchor
    restoreSaved()
  }

  /// The row flash's colour: the standard blue, faint (item 040516).
  static let flashColor = StandardBlue.nsColor.withAlphaComponent(0.25)

  /// A highlight over a row that fades in `flashDuration`.
  private func flash(_ place: StaticTranscriptStack.Placement) {
    let highlight = NSView(
      frame: NSRect(x: 0, y: place.top, width: document.bounds.width, height: place.height))
    highlight.wantsLayer = true
    highlight.layer?.backgroundColor = Self.flashColor.cgColor
    document.addSubview(highlight)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.flashDuration
      highlight.animator().alphaValue = 0
    }
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(Self.flashDuration))
      highlight.removeFromSuperview()
    }
  }

  // MARK: Following

  /// Runs the controller's own change to the document or the viewport: a bounds change
  /// inside it is not the human's.
  private func moving(_ change: () -> Void) {
    ownMoves += 1
    defer { ownMoves -= 1 }
    change()
  }

  /// After a change: at the end if following, else where the anchor says.
  private func settle(_ anchor: TranscriptListGeometry.Anchor?) {
    if isFollowing {
      pin()
    } else if let anchor {
      restore(anchor)
    }
  }

  private func restore(_ anchor: TranscriptListGeometry.Anchor) {
    let top = order.firstIndex(of: anchor.row).map { placements[$0].top }
    scroll(
      to: TranscriptListGeometry.offset(
        restoring: anchor, rowTop: top, contentHeight: document.frame.height,
        viewportHeight: clip.bounds.height))
  }

  /// The viewport's bottom at the document's, by point.
  private func pin() {
    scroll(
      to: TranscriptListGeometry.endOffset(
        contentHeight: document.frame.height, viewportHeight: clip.bounds.height))
  }

  private func scroll(to offset: CGFloat) {
    guard abs(clip.bounds.origin.y - offset) > 0.5 else { return }
    moving {
      clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: offset))
      scrollView.reflectScrolledClipView(clip)
    }
  }

  /// The first visible row that draws something and is still there after the update
  /// (`staying`; nil when no row is leaving), and where the viewport is against its top.
  private func currentAnchor(
    staying: Set<TranscriptRowID>? = nil
  ) -> TranscriptListGeometry.Anchor? {
    let top = clip.bounds.minY
    guard placements.count == order.count,
      let first = StaticTranscriptStack.firstVisible(placements, viewportTop: top)
    else { return nil }
    for row in first..<order.count
    where placements[row].height > 0 && staying?.contains(order[row]) != false {
      return TranscriptListGeometry.anchor(
        row: order[row], rowTop: placements[row].top, viewportTop: top)
    }
    return nil
  }

  /// Following or held; held, the "N new" count starts after `after` (default: the last
  /// entry now).
  private func setFollowing(_ following: Bool, after: Int? = nil) {
    guard following != isFollowing else { return }
    isFollowing = following
    // On the next turn: the callback writes SwiftUI state, and this can run inside the
    // representable's update.
    let heldAfter = following ? nil : (after ?? entries.last?.id)
    heldAfterID = heldAfter
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.onFollowChange?(!following, heldAfter) }
    }
  }

  /// Back to the live end, following: Jump to Latest.
  func follow() {
    setFollowing(true)
    pin()
  }

  @objc private func clipBoundsChanged(_ notification: Notification) {
    // AppKit resets the clip view as the view leaves its window: not a scroll.
    guard document.window != nil else { return }
    mount(scrolled: true)
    updateArrow()
    linkPointer?.scrolled()
    let userMoved = TranscriptListGeometry.isUserMovement(
      liveScrolling: isLiveScrolling, lastUserEvent: lastUserEvent,
      now: ProcessInfo.processInfo.systemUptime, ownMoves: ownMoves)
    // His own scroll wins over a place still to find and a call still to show.
    if userMoved {
      pendingRestore = nil
      pendingPlace = nil
      pendingReveal = nil
    }
    setFollowing(
      TranscriptListGeometry.isFollowing(
        isFollowing, userMoved: userMoved, offset: clip.bounds.minY,
        contentHeight: document.frame.height, viewportHeight: clip.bounds.height))
  }

  /// The viewport changed size (the bottom bar growing, the window, a divider): the width
  /// is noted, and a following transcript stays at its end.
  @objc private func clipFrameChanged(_ notification: Notification) {
    guard isShown, document.window != nil else { return }
    widthChanged()
    if isFollowing { pin() }
    mount()
  }

  @objc private func liveScrollStarted(_ notification: Notification) {
    isLiveScrolling = true
    MouseMoveCap.shared.scrollPhase(isIdle: false, for: pane)
  }

  @objc private func liveScrollEnded(_ notification: Notification) {
    isLiveScrolling = false
    // The momentum's last bounds changes are his too.
    lastUserEvent = ProcessInfo.processInfo.systemUptime
    MouseMoveCap.shared.scrollPhase(isIdle: true, for: pane)
  }
}

// MARK: Clicks and the context menu

extension StaticTranscriptController {
  /// The row under `point` (the document's coordinates), and the point in the row's own;
  /// nil between rows or in the margin.
  private func row(at point: CGPoint) -> (index: Int, view: any StaticTranscriptRow, local: CGPoint)? {
    guard placements.count == order.count else { return nil }
    for index in StaticTranscriptStack.rows(placements, from: point.y, to: point.y + 1)
    where placements[index].height > 0 {
      guard let view = views[order[index]], view.frame.contains(point) else { continue }
      return (index, view, CGPoint(x: point.x - view.frame.minX, y: point.y - view.frame.minY))
    }
    return nil
  }

  /// The entry a row shows, as it was built.
  private func entry(at index: Int) -> (id: Int, entry: MicaTranscript.Entry)? {
    guard case .entry(let entryID) = order[index], let entry = built[entryID] else { return nil }
    return (entryID, entry)
  }

  /// The shared row under `point` (the document's coordinates), as at the last apply
  /// (its tooltip current), with the entry it is in; nil between rows or parts.
  private func sharedRow(
    of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)
  ) -> (entryID: Int, row: TranscriptRow)? {
    guard case .entry(let entryID) = order[hit.index], let entryRow = hit.view as? StaticEntryRow,
      let part = entryRow.part(at: hit.local)
    else { return nil }
    let drawn = entryRow.rows[part]
    let current = entryRows[entryID]?.first { $0.id == drawn.id } ?? drawn
    return (entryID, current)
  }

  /// The greyed lines the menu at `point` (the document's coordinates) opens with
  /// (`StaticRowInfo`: when the row happened, its turn's usage on the turn's last row, the
  /// shell a command ran in); none between rows, or for a row with none (the streaming
  /// reply, the working line, a divider).
  func infoLines(at point: CGPoint) -> [String] {
    guard let hit = row(at: point), let found = sharedRow(of: hit) else { return [] }
    return StaticRowInfo.lines(of: found.row, at: built[found.entryID]?.at) { [pane] shell in
      pane.shells.labels[shell]
    }
  }

  /// Whether the pointing hand shows at `point` (the document's coordinates): over an entry's
  /// row, grown by half the gap between entries above and below, at any x across the column, so
  /// two neighbours' areas meet (020349). Not over a divider (the date line, "attached"), the
  /// streaming reply, the working line or the replay's end marker, nor below the last entry.
  /// It asks for no click target: an entry with none (a denied call) still gets the hand.
  func pointsHand(at point: CGPoint) -> Bool {
    guard placements.count == order.count else { return false }
    let half = StaticTranscriptStyle.entryGap / 2
    for index in StaticTranscriptStack.rows(placements, from: point.y - half, to: point.y + half + 1)
    where placements[index].height > 0 {
      guard case .entry(let entryID) = order[index], let view = views[order[index]],
        let content = built[entryID]?.content, content != .historyEnd
      else { continue }
      let frame = view.frame
      guard point.y >= frame.minY - half, point.y < frame.maxY + half else { continue }
      if let entryRow = view as? StaticEntryRow {
        // The part nearest the point, so the gap above a divider takes the divider's arrow.
        let local = CGPoint(
          x: min(max(point.x - frame.minX, 0), max(frame.width - 1, 0)),
          y: min(max(point.y - frame.minY, 0), max(frame.height - 1, 0)))
        if let part = entryRow.part(at: local), entryRow.rows[part].kind.isDividerRow { return false }
      }
      return true
    }
    return false
  }

  /// What a plain click at `point` (the document's coordinates) does; nil, nothing (the
  /// composer still takes the keyboard).
  func target(at point: CGPoint) -> StaticClickTarget? {
    hit(at: point)?.target
  }

  /// What a plain click at `point` does, and the row it is in.
  private func hit(at point: CGPoint) -> (row: TranscriptRowID, target: StaticClickTarget)? {
    guard let hit = row(at: point) else { return nil }
    let rowID = order[hit.index]
    guard let target = target(of: hit) else { return nil }
    return (rowID, target)
  }

  /// A link in the text under the point, else a card's header (it opens or closes), else
  /// the action of the line there
  /// (`TranscriptLine.action`, scopekit's): a file in a viewer, a command's shell at that
  /// command, a compaction's summary, Show Earlier.
  private func target(
    of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)
  ) -> StaticClickTarget? {
    if let link = link(of: hit) { return .link(link) }
    // The working row opens Model Output in the detail panel (094509).
    if order[hit.index] == .working {
      return pane.showModelOutput == nil ? nil : .modelOutput
    }
    if let card = shownHeader(of: hit) { return .toggleShown(card) }
    guard let found = sharedRow(of: hit) else { return nil }
    if case .line(let line) = found.row.kind, let action = line.action,
      let target = target(of: action, entryID: found.entryID)
    {
      return target
    }
    // Anywhere else on an entry: it opens in the detail panel (113518).
    if case .divider = found.row.kind { return nil }
    return detailsTarget(forEntry: found.entryID)
  }

  /// Tells the panel where the marked cell is (its middle, down from the window's top), or
  /// nil when there is none or it is scrolled out of view, so the panel's arrow follows it.
  private func updateArrow() {
    var middle: CGFloat?
    let markedView: NSView? =
      markedCall.flatMap { views[.entry($0)] } ?? (markedWorking ? views[.working] : nil)
    if let view = markedView, let window = view.window, view.frame.intersects(clip.bounds) {
      let inWindow = view.convert(view.bounds, to: nil)
      middle = (window.contentView?.bounds.height ?? 0) - inWindow.midY
    }
    let window = middle == nil ? nil : document.window.map(ObjectIdentifier.init)
    if pane.toolCallsPick.arrowY != middle { pane.toolCallsPick.arrowY = middle }
    if pane.toolCallsPick.arrowWindow != window { pane.toolCallsPick.arrowWindow = window }
  }

  /// A call's state without scanning the entries (140642): a row that is not a tool row reads
  /// no call; a call with a result ended (`callResults`, `ok` says how); only a tool row with no
  /// result asks `callDetail` whether it runs: the one or two running calls.
  private func callResult(for entry: MicaTranscript.Entry) -> StaticSharedRows.CallResult {
    let entryID = entry.id
    let rows = entryRows[entryID] ?? []
    var detail: CallDetail?
    if case .tool = entry.content {
      if let ended = transcript.callResults[entryID] {
        return StaticSharedRows.callResult(running: false, ok: ended.ok, rows: rows)
      }
      WorkCounts.callDetailReads += 1
      detail = transcript.callDetail(forEntry: entryID)
    }
    let result = StaticSharedRows.callResult(detail, rows: rows)
    // The call waiting on the human's answer: the latest call, while an approval is open.
    var approving = false
    if case .approve? = transcript.gate { approving = true }
    return StaticSharedRows.waiting(
      result, approving: approving, latestCall: latestToolID, entry: entryID)
  }

  /// A click on any entry picks it for the detail panel: nil without a pane to show it in, and
  /// for the replay's end marker.
  private func detailsTarget(forEntry entryID: Int) -> StaticClickTarget? {
    guard pane.showCallDetails != nil, let content = built[entryID]?.content, content != .historyEnd
    else { return nil }
    return .callDetails(entryID)
  }

  /// The link a file path leads to, when links are offered and the path resolves.
  private func fileTarget(_ path: String) -> StaticClickTarget? {
    guard pane.viewerLinks?.offered() == true, let base = pane.baseURL,
      let file = TranscriptFileLinks.resolve(
        path, base: base, macrospace: pane.viewerLinks?.macrospaceRoot)
    else { return nil }
    return .link(.file(file.file.path))
  }

  /// The link the menu offers at `hit`: a link in the text or a line whose click is one, and a
  /// file call's path, whose click shows the call but whose menu keeps its link items (113518).
  private func menuLink(of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)) -> StaticLink.Target? {
    if case .link(let link)? = target(of: hit) { return link }
    if let found = sharedRow(of: hit), case .tool? = built[found.entryID]?.content,
      case .line(let line) = found.row.kind, case .openFile(let path)? = line.action,
      case .link(let link)? = fileTarget(path)
    {
      return link
    }
    return nil
  }

  private func target(of action: TranscriptLine.Action, entryID: Int) -> StaticClickTarget? {
    // A tool call's file or shell opens the call in the panel, not a viewer (113518).
    if case .tool? = built[entryID]?.content {
      switch action {
      case .openFile, .goToShell: return detailsTarget(forEntry: entryID)
      default: break
      }
    }
    switch action {
    case .openFile(let path):
      return fileTarget(path)
    case .goToShell(_, let runID):
      guard let run = transcript.shellRun(forEntry: entryID), run.id == runID else { return nil }
      return .reveal(run)
    case .showCompaction:
      return .compaction(entryID)
    case .showEarlier:
      return transcript.canLoadEarlier ? .link(.showEarlier) : nil
    case .showCallDetails(let entry):
      // A tool line with no other action: its call in the agent's Tool Calls pane (macs-2).
      return pane.showCallDetails == nil ? nil : .callDetails(entry)
    }
  }

  /// The entry of the card of shown text whose header is under the point; nil anywhere else.
  private func shownHeader(
    of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)
  ) -> Int? {
    guard case .entry(let entryID) = order[hit.index], let entryRow = hit.view as? StaticEntryRow,
      let part = entryRow.part(at: hit.local), let card = entryRow.parts[part] as? StaticShownRow
    else { return nil }
    let local = CGPoint(x: hit.local.x - card.frame.minX, y: hit.local.y - card.frame.minY)
    return card.isHeader(local) ? entryID : nil
  }

  /// Opens or closes a card of shown text: its entry's row is built again.
  func toggleShown(_ entryID: Int) {
    if collapsedShown.remove(entryID) == nil { collapsedShown.insert(entryID) }
    inputsChanged = true
    apply()
  }

  /// The link in the text under the point.
  private func link(
    of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)
  ) -> StaticLink.Target? {
    StaticLink.at(hit.local, in: hit.view)?.target
  }

  /// Does what a plain click at `point` does; true when it did something.
  @discardableResult
  func click(at point: CGPoint) -> Bool {
    guard let target = target(at: point) else { return false }
    return perform(target)
  }

  /// A plain press with selection on (the document's coordinates): notes what is there.
  func press(at point: CGPoint) {
    pressed = hit(at: point)
  }

  /// Its release: acts on what the press noted, only if the same row is still under the
  /// pointer with the same thing there; true when it did something.
  @discardableResult
  func release(at point: CGPoint) -> Bool {
    defer { pressed = nil }
    guard let pressed, let now = hit(at: point), now.row == pressed.row, now.target == pressed.target
    else { return false }
    return perform(pressed.target)
  }

  private func perform(_ target: StaticClickTarget) -> Bool {
    switch target {
    case .link(let link):
      follow(link)
    case .reveal(let run):
      guard pane.shells.canReveal(run) else { return false }
      pane.shells.reveal(run)
    case .compaction(let entryID):
      return showSummary(of: entryID)
    case .callDetails(let entry):
      guard let show = pane.showCallDetails else { return false }
      show(entry)
    case .toggleShown(let entryID):
      toggleShown(entryID)
    case .modelOutput:
      guard let show = pane.showModelOutput else { return false }
      show()
    }
    return true
  }

  /// Width of a compaction summary's popover, and the most of its height shown before it
  /// scrolls.
  static let summaryWidth: CGFloat = 480
  static let summaryMaxHeight: CGFloat = 420

  /// A compaction's summary, in a popover by its line (the Mac's viewer for it, as the
  /// phone's is a sheet): the markdown drawn as an answer, scrolling when long. True when
  /// it opened.
  @discardableResult
  func showSummary(of entryID: Int) -> Bool {
    guard let text = entryRows[entryID]?.lazy.compactMap(\.compactionSummary).first,
      let view = views[.entry(entryID)], view.superview === document
    else { return false }
    summaryPopover?.close()
    let padding = StaticTranscriptStyle.blockPadding
    let body = StaticMarkdownRows.answer(text)
    let width = Self.summaryWidth - 2 * padding
    let height = body.layout(forWidth: width)
    body.frame = CGRect(x: 0, y: 0, width: width, height: height)
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = height > Self.summaryMaxHeight - 2 * padding
    scroll.documentView = body
    let shown = min(height, Self.summaryMaxHeight - 2 * padding)
    let content = NSView(frame: CGRect(x: 0, y: 0, width: Self.summaryWidth, height: shown + 2 * padding))
    scroll.frame = content.bounds.insetBy(dx: padding, dy: padding)
    scroll.autoresizingMask = [.width, .height]
    content.addSubview(scroll)
    let controller = NSViewController()
    controller.view = content
    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentViewController = controller
    popover.contentSize = content.frame.size
    popover.show(relativeTo: view.frame, of: document, preferredEdge: .maxY)
    summaryPopover = popover
    summaryEntry = entryID
    return true
  }

  /// Closes the summary's popover: when its row goes or is built again (`id`, the row it is
  /// anchored to), or with no `id`, when the pane hides or leaves its window.
  private func closeSummary(of id: TranscriptRowID? = nil) {
    guard let popover = summaryPopover else { return }
    if let id {
      guard case .entry(let entryID) = id, entryID == summaryEntry else { return }
    }
    popover.close()
    summaryPopover = nil
    summaryEntry = nil
  }

  /// The summary a compaction line shows, for its Copy Summary item.
  private func summaryText(of hit: (index: Int, view: any StaticTranscriptRow, local: CGPoint)) -> String? {
    sharedRow(of: hit)?.row.compactionSummary
  }

  /// A link's click, as the SwiftUI transcript's: a file of the microspace in a viewer or
  /// an editor (⌥ the other), anything else as the link policy says (`followURL`); where
  /// by the keys held (`LinkClick`, 045514): ⌘ the content panel, ⌥⌘ a new window, and a
  /// web page or document ⌘-clicked opens behind.
  private func follow(_ link: StaticLink.Target) {
    let click = LinkClick.current
    switch link {
    case .url(let string):
      Self.followURL(
        string, base: pane.baseURL, links: pane.viewerLinks, click: click, opener: linkOpener)
    case .showEarlier:
      pane.loadEarlier()
    case .viewer(let path):
      pane.viewerLinks?.reveal(path)
    case .editor(let path):
      pane.viewerLinks?.revealEditor(path)
    case .file(let path):
      // ⌥-click opens the other kind: a viewer for a text file, an editor otherwise.
      pane.viewerLinks?.open(URL(fileURLWithPath: path), click, nil)
    }
  }

  /// A click on a written link (205003): a file of the window's microspaces opens in a
  /// viewer or an editor, or where `click` says (045514); anything else goes through
  /// `LinkPolicy`, so a web or mail address and a document open (behind FXMacroscope for a
  /// ⌘-click), any other file is shown in Finder, and any other scheme (`fx-macroscope:`,
  /// `ssh:`) beeps, whatever the keys. A path, or the app's own `fx-macroscope-file:` link,
  /// resolves against `base` first.
  static func followURL(
    _ string: String, base: URL?, links: ViewerLinks?, click: LinkClick, opener: LinkOpener
  ) {
    guard let url = URL(string: string) else { return opener.refuse() }
    let file = base.flatMap { TranscriptFileLinks.target(of: url, base: $0, macrospace: links?.macrospaceRoot) }
    let action = LinkPolicy.action(
      for: file?.file ?? url, isViewerFile: { links?.isViewerFile($0) ?? false })
    if case .viewer(let target) = action, let links {
      links.open(file?.file ?? target, click, file?.place)
    } else {
      click.perform(action, with: opener)
    }
  }

  /// The file a link leads to, and the place in it; nil for a web page or Show Earlier.
  private func linkFile(_ link: StaticLink.Target) -> (url: URL, place: EditorPlace?)? {
    Self.linkFile(link, base: pane.baseURL, macrospace: pane.viewerLinks?.macrospaceRoot)
  }

  /// The same, against `base`: the one resolver the click, the menu and the missing-link
  /// check (`MissingLinkCheck`, 085313) all use.
  static func linkFile(
    _ link: StaticLink.Target, base: URL?, macrospace: URL?
  ) -> (url: URL, place: EditorPlace?)? {
    switch link {
    case .url(let string):
      guard let url = URL(string: string), let base,
        let file = TranscriptFileLinks.target(of: url, base: base, macrospace: macrospace)
      else { return nil }
      return (file.file, file.place)
    case .viewer(let path), .editor(let path):
      guard let base else { return nil }
      return (base.appendingPathComponent(path).standardizedFileURL, nil)
    case .file(let path):
      return (URL(fileURLWithPath: path), nil)
    case .showEarlier:
      return nil
    }
  }

  /// The pointer is at `point` of the document, or out of the transcript (nil): the chip
  /// under it deepens its tint (item 101059); only the two rows concerned are built again.
  func pointerMoved(to point: CGPoint?) {
    let call = point.flatMap { chipCall(at: $0) }
    guard call != hoveredCall else { return }
    hoveredCall = call
    inputsChanged = true
    apply()
  }

  /// The call whose chip is under `point`: its entry id; nil between chips, and right of one.
  /// The agent's text cell hovers too, as a call's does (020349, package D).
  private func chipCall(at point: CGPoint) -> Int? {
    guard let hit = row(at: point), let found = sharedRow(of: hit) else { return nil }
    if let entryRow = hit.view as? StaticEntryRow, let index = entryRow.part(at: hit.local),
      (entryRow.parts[index] as? StaticAnswerRow)?.look != nil
    {
      return found.entryID
    }
    guard let content = built[found.entryID]?.content,
      StaticSharedRows.isCallLine(found.row, entry: found.entryID, content: content),
      let entryRow = hit.view as? StaticEntryRow, let index = entryRow.part(at: hit.local),
      let painted = entryRow.parts[index] as? StaticPaintedRow,
      let box = painted.drawnFills.first?.frame,
      hit.local.x - painted.frame.minX <= box.maxX
    else { return nil }
    return found.entryID
  }

  /// The hover pop-up's text for a link under `point` (085434): where it goes, and what a
  /// click does; nil off a link, and for one with no target (Show Earlier, a shell line).
  func hoverContent(at point: CGPoint) -> LinkHoverContent? {
    guard case .link(let link)? = target(at: point), let text = linkText(link),
      let url = linkURL(link)
    else { return nil }
    // A link to a missing file (085313) says so, in red, and offers no click.
    if let base = pane.baseURL, let links = pane.viewerLinks,
      MissingLinkCheck(base: base, macrospace: links.macrospaceRoot, roots: links.linkRoots).isMissing(link)
    {
      return LinkHoverContent(target: text, hints: nil, status: MissingLink.hoverStatus)
    }
    let opensInApp = pane.viewerLinks?.model?.linkRow(for: url) != nil
    return LinkHoverContent(
      target: text, hints: LinkClick.hints(for: url, opensInApp: opensInApp), status: nil)
  }

  /// Where a link leads: its file, or a web page's address; nil for Show Earlier.
  private func linkURL(_ link: StaticLink.Target) -> URL? {
    if let file = linkFile(link) { return file.url }
    if case .url(let string) = link { return URL(string: string) }
    return nil
  }

  /// What a link copies: a file's path, a page's address, a notice's path.
  private func linkText(_ link: StaticLink.Target) -> String? {
    switch link {
    case .url(let string):
      if let url = URL(string: string), let base = pane.baseURL,
        let file = TranscriptFileLinks.target(
          of: url, base: base, macrospace: pane.viewerLinks?.macrospaceRoot)
      {
        return file.file.path
      }
      return string
    case .viewer(let path), .editor(let path), .file(let path):
      return path
    case .showEarlier:
      return nil
    }
  }

  /// The context menu at `point` (the document's coordinates):
  ///
  /// - **Greyed lines first,** saying when the row happened and more (`infoLines(at:)`, in
  ///   place of a hover), then a separator.
  /// - **A link's menu,** its row's (`AppModel.linkMenuPlan`, 021502): the row's items, or
  ///   a link with no row's, then Open Link and Copy Link; Copy Link alone without a window.
  /// - **Then the Copy items,** each named for what it copies and none twice: Copy (the
  ///   selection, only when there is one), the answer's block (Copy Code, Copy Paragraph,
  ///   …; left out when it is the whole answer), the row by its kind (Copy Answer, Copy
  ///   Message, Copy Tool Call, …), Copy from Here.
  /// - **A tool line's Show Call Details** last (macs-2), after a separator: its call in the
  ///   agent's Tool Calls pane, whatever the line's click does.
  /// - **Nil** when there is nothing to offer.
  func menu(at point: CGPoint) -> NSMenu? {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for line in infoLines(at: point) {
      let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
      item.isEnabled = false
      menu.addItem(item)
    }
    let infoCount = menu.items.count
    let hit = row(at: point)
    if let hit, order[hit.index] == .working, let show = pane.showModelOutput {
      menu.addItem(StaticMenuAction.item(ModelOutputLook.showTitle, show))
    }
    // A link in the text, or a line whose click is one (a file call's path).
    if let hit, let link = menuLink(of: hit), let text = linkText(link) {
      if let model = pane.viewerLinks?.model {
        let builder = RowMenuBuilder(
          model: model, window: { [weak self] in self?.scrollView.window },
          copyText: { [weak self] in self?.copy($0) })
        linkMenus = builder
        builder.fillLinkMenu(menu, to: linkURL(link), line: linkFile(link)?.place, copyText: text)
      } else {
        menu.addItem(StaticMenuAction.item("Copy Link") { [weak self] in self?.copy(text) })
      }
      menu.addItem(.separator())
    }
    if selection.hasSelection {
      menu.addItem(
        StaticMenuAction.item("Copy") { [weak self] in
          guard let self else { return }
          selection.copy(to: pasteboard)
        })
    }
    if let hit, let found = entry(at: hit.index), found.entry.content != .historyEnd {
      let entryID = found.id
      let content = found.entry.content
      let rowText = TranscriptCopyText.row(content, in: transcript)
      if let found = (hit.view as? StaticEntryRow)?.answer(at: hit.local),
        let block = found.row.block(at: found.local),
        let title = TranscriptCopyText.blockTitle(block)
      {
        let text = TranscriptCopyText.block(block)
        if text != rowText {
          menu.addItem(StaticMenuAction.item(title) { [weak self] in self?.copy(text) })
        }
      }
      // A compaction's summary, which its popover shows but can't select.
      if let summary = summaryText(of: hit) {
        menu.addItem(StaticMenuAction.item("Copy Summary") { [weak self] in self?.copy(summary) })
      }
      menu.addItem(
        StaticMenuAction.item(TranscriptCopyText.rowTitle(content)) { [weak self] in
          self?.copy(rowText)
        })
      menu.addItem(
        StaticMenuAction.item("Copy from Here") { [weak self] in
          self?.copy(self?.pane.transcriptText(fromEntry: entryID))
        })
      if let show = callDetailsAction(forEntry: entryID) {
        menu.addItem(.separator())
        menu.addItem(StaticMenuAction.item(ToolCallsLook.showCallDetailsTitle, show))
      }
      // A tool call's click opens the panel (113518), so its old click actions live here.
      if case .tool = content, let run = transcript.shellRun(forEntry: entryID) {
        menu.addItem(
          StaticMenuAction.item("Go to Shell") { [weak self] in _ = self?.perform(.reveal(run)) })
      }
    }
    // Only greyed lines is nothing to offer; with Copy items, a separator under them.
    if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
    guard menu.items.count > infoCount else { return nil }
    if infoCount > 0 { menu.insertItem(.separator(), at: infoCount) }
    return menu
  }

  /// Show Call Details' action for the row of entry `entryID`: nil unless it is a tool row
  /// and the pane has an agent to show it for.
  func callDetailsAction(forEntry entryID: Int) -> (@MainActor () -> Void)? {
    guard let show = pane.showCallDetails, transcript.callDetail(forEntry: entryID) != nil
    else { return nil }
    return { show(entryID) }
  }

  private func copy(_ text: String?) {
    guard let text else { return }
    TranscriptCopyCoordinator.putOnPasteboard(text, board: pasteboard)
  }
}

extension StaticTranscriptController: StaticSelectionSource {
  var selectionOrder: [TranscriptRowID] { order }
  var selectionPlacements: [StaticTranscriptStack.Placement] { placements }

  func selectionFrame(_ id: TranscriptRowID) -> CGRect? { views[id]?.frame }

  /// The entry's shared rows decide what is skipped and what is whole
  /// (`StaticSelectionText.unit`); the rest is the row's own text.
  func selectionUnit(_ id: TranscriptRowID) -> StaticSelectionUnit {
    switch id {
    case .working:
      return .skipped
    case .streaming:
      break
    case .entry(let entryID):
      guard let rows = builtRows[entryID] else { return .skipped }
      if let unit = StaticSelectionText.unit(for: rows) { return unit }
    }
    guard let row = views[id] as? any StaticSelectableRow else { return .skipped }
    return .pieces(row.selectionPieces)
  }
}
