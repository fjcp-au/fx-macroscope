import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol
import Observation

// The transcript As Text (S9 part A, the human, 22 Nov): the loaded rows as one selectable,
// searchable text body, plain text in one font (`PlainTranscriptStyle`; 23 Nov), its long
// lines running on and scrolling sideways unless View › Wrap Lines is on for the agent
// (`ProtocolPane.transcriptWraps`), kept up to date by the
// smallest edit (`PlainTranscriptDiff`, `PlainTranscriptStorage`) so a live session never
// lays the whole body out again. All AppKit since macs-1 of the Finder look (29 Nov): the
// container (`TranscriptContainerView`) builds it while the mode is As Text.

/// The text body with what it says around it: "Nothing yet." over an empty transcript, and
/// a first line when earlier rows are not loaded (the body holds the loaded rows only).
@MainActor
final class PlainTranscriptPanelView: NSView {
  static let emptyText = "Nothing yet."
  static let earlierText = "Earlier rows are not loaded: Show Earlier in Rendered"

  let controller: PlainTranscriptController
  private let pane: ProtocolPane
  private let earlierLabel = PlainTranscriptPanelView.label(PlainTranscriptPanelView.earlierText)
  private let emptyLabel = PlainTranscriptPanelView.label(PlainTranscriptPanelView.emptyText)

  init(pane: ProtocolPane) {
    self.pane = pane
    controller = PlainTranscriptController(pane: pane)
    super.init(frame: .zero)
    addSubview(controller.scrollView)
    addSubview(earlierLabel)
    addSubview(emptyLabel)
    controller.onLabelsChange = { [weak self] in self?.updateLabels() }
    updateLabels()
    controller.start()
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  private static func label(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = StaticTranscriptStyle.secondary
    label.textColor = StaticTranscriptStyle.color(.secondary)
    label.lineBreakMode = .byTruncatingTail
    return label
  }

  /// Reads the entries' count and the omitted count only: the streaming text is the
  /// controller's to read. Lays out again only when a label comes or goes, not for each
  /// streamed delta.
  private func updateLabels() {
    let transcript = pane.transcript
    let earlierHidden = transcript.earlierOmitted == 0
    let emptyHidden = !transcript.entries.isEmpty
    guard earlierHidden != earlierLabel.isHidden || emptyHidden != emptyLabel.isHidden else { return }
    earlierLabel.isHidden = earlierHidden
    emptyLabel.isHidden = emptyHidden
    needsLayout = true
  }

  override func layout() {
    super.layout()
    var top: CGFloat = 0
    if !earlierLabel.isHidden {
      let height = earlierLabel.intrinsicContentSize.height
      let indent = StaticTranscriptStyle.indent
      earlierLabel.frame = CGRect(
        x: indent, y: StaticTranscriptStyle.blockPadding, width: max(0, bounds.width - 2 * indent),
        height: height)
      top = earlierLabel.frame.maxY
    }
    controller.setFrame(
      CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top)))
    let size = emptyLabel.intrinsicContentSize
    let body = controller.scrollView.frame
    emptyLabel.frame = CGRect(
      x: body.midX - size.width / 2, y: body.midY - size.height / 2, width: size.width,
      height: size.height)
  }
}

/// The Text view's text view: while its lines run on, never narrower than the pane (so a
/// click or a drag right of a short line still lands in it), and refitted to its text when
/// the pane is resized rather than stretched by the change.
final class PlainTranscriptTextView: NSTextView {
  override func setFrameSize(_ newSize: NSSize) {
    var size = newSize
    if isHorizontallyResizable, let clip = superview as? NSClipView {
      size.width = max(size.width, clip.bounds.width)
    }
    super.setFrameSize(size)
  }

  override func resize(withOldSuperviewSize oldSize: NSSize) {
    guard isHorizontallyResizable else { return super.resize(withOldSuperviewSize: oldSize) }
    sizeToFit()
  }
}

/// An `NSTextView` in an `NSScrollView`, holding the transcript as text: not editable,
/// selectable, with the find bar (⌘F while it has focus).
///
/// - **Updates:** it watches the entries, the gate, the streaming text and Wrap Lines itself
///   (`withObservationTracking`, as `StaticTranscriptController` does); each change diffs
///   every entry (a full pass, at most `MicaTranscript.maxEntries`) and applies the plan to
///   the text storage.
/// - **The stream:** a change to the streaming text alone is applied at most every 250 ms,
///   always the latest text (a throttle, not a debounce: the reply grows on screen).
/// - **Follow:** at the bottom (within 4 pt) before an edit, it scrolls to the end after;
///   scrolled up, it stays, keeping the first visible character in place across a drop
///   from the front or a prepend. The human's own send follows, as in the rows. Following, a
///   resize (the first layout included) keeps it at the end (`setFrame`).
/// - **Hidden:** while the pane is hidden nothing is applied; the first update after it
///   shows again catches up in one plan.
/// - **Selection:** `NSTextView` keeps a selection over an edit after it; an edit before or
///   through it (a replaced tail) clears it.
@MainActor
final class PlainTranscriptController: NSObject {
  /// What the body should show.
  struct Inputs: Equatable {
    var pieces: [PlainTranscriptPiece]
    var streaming: String?
    var gate: String?
  }

  /// The least time between two applies of the streaming text alone.
  static let streamGap: TimeInterval = 0.25
  /// How near the bottom counts as at it.
  static let followSlack: CGFloat = 4

  let scrollView: NSScrollView
  let textView: PlainTranscriptTextView
  /// Whether long lines wrap at the view's width; off, they run on (the default).
  private(set) var wraps = false
  let store: PlainTranscriptStorage
  private weak var pane: ProtocolPane?
  private var latest: Inputs?
  private var isShown = true
  private var needsCatchUp = false
  private var lastApply: TimeInterval = 0
  private var isApplyPending = false
  private var isStarted = false
  /// Set while this view edits or scrolls itself: its own bounds changes are not the human's.
  private var isEditing = false
  /// Held: the human scrolled up off the bottom.
  private(set) var isReadingUp = false
  /// The approval this view has followed (`followOpenApproval`); nil once the gate leaves
  /// it, and at init, so a new view follows the one open.
  private var followedApproval: MicaTranscript.Gate?
  /// Held or following, and the last piece's id when it was held (for the capsule's count).
  var onFollowChange: ((_ isHeld: Bool, _ heldAfter: Int?) -> Void)?
  /// The entries' count or the omitted count may have changed (the panel's labels).
  var onLabelsChange: (() -> Void)?

  init(pane: ProtocolPane) {
    self.pane = pane
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    // TextKit 1: the keeping of a reader's place reads its line fragments.
    let textView = PlainTranscriptTextView(usingTextLayoutManager: false)
    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = false
    textView.usesFindBar = true
    textView.isIncrementalSearchingEnabled = true
    textView.drawsBackground = false
    textView.textContainerInset = NSSize(
      width: TranscriptStyle.indent, height: TranscriptStyle.entryGap / 2)
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.autoresizingMask = [.width]
    textView.setAccessibilityLabel("Transcript as text")
    scrollView.documentView = textView
    Self.layOut(textView, in: scrollView, wraps: false)
    self.scrollView = scrollView
    self.textView = textView
    store = PlainTranscriptStorage(storage: textView.textStorage ?? NSTextStorage()) {
      [weak pane] piece in
      PlainTranscriptStyle.attributed(piece.content, text: pane?.transcript.text(piece.content) ?? "")
    }
    super.init()
    scrollView.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(boundsChanged(_:)), name: NSView.boundsDidChangeNotification,
      object: scrollView.contentView)
  }

  /// Shows the transcript as it is and starts watching it. Once.
  func start() {
    guard !isStarted else { return }
    isStarted = true
    update()
    observe()
  }

  /// Watches what the body and the labels read; `onChange` comes before the change, so it
  /// asks for a main-queue turn, which reads, applies and watches again.
  private func observe() {
    guard let pane else { return }
    withObservationTracking {
      let transcript = pane.transcript
      _ = transcript.entries
      _ = transcript.streamingText
      _ = transcript.gate
      _ = transcript.approvalOffer
      _ = transcript.earlierOmitted
      _ = pane.transcriptWraps
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.update()
          self.observe()
        }
      }
    }
  }

  /// Reads the pane now and applies it (or keeps it for when it shows).
  private func update() {
    guard let pane else { return }
    let transcript = pane.transcript
    let inputs = Inputs(
      pieces: PlainTranscriptPiece.pieces(of: transcript.entries),
      streaming: transcript.streamingText,
      gate: PlainTranscriptStyle.gateLine(transcript.gate, offer: transcript.approvalOffer))
    setWraps(pane.transcriptWraps)
    receive(inputs, shown: isShown)
    if case .approve? = transcript.gate {} else { followedApproval = nil }
    followOpenApproval()
    onLabelsChange?()
  }

  /// The first time the view is shown with an approval open, it goes to the end and
  /// follows, scrolled up or not, as the rows do
  /// (`StaticTranscriptController.followOpenApproval`). Only an approval: a question
  /// leaves a held view where it is.
  private func followOpenApproval() {
    guard let gate = pane?.transcript.gate, case .approve = gate, gate != followedApproval,
      isShown, isStarted
    else { return }
    followedApproval = gate
    follow()
  }

  /// `paneShown`, from the container: shown again, it catches up in one plan.
  func setShown(_ shown: Bool) {
    guard shown != isShown else { return }
    isShown = shown
    // `update` follows an approval that opened while it was hidden.
    if shown, isStarted { update() }
  }

  /// Wraps long lines at the view's width, or lets them run on, keeping the reader's
  /// place: following the end, still at the end; else the first visible character
  /// still at the top (a reflow moves every line, so a kept y would land elsewhere).
  func setWraps(_ wraps: Bool) {
    guard wraps != self.wraps else { return }
    self.wraps = wraps
    let wasAtBottom = isAtBottom
    let anchor = wasAtBottom ? nil : firstVisible()
    isEditing = true
    defer { isEditing = false }
    Self.layOut(textView, in: scrollView, wraps: wraps)
    if wasAtBottom {
      scrollToEnd()
    } else if let anchor {
      place(anchor.index, offset: 0)
    }
  }

  /// The text view's width, as a text editor's: wrapping, the container tracks the
  /// view, which is as wide as the scroll view; not, the container is as wide as it can
  /// be and the view grows with its longest line, scrolling sideways (and back to the
  /// left on a change to wrapping).
  static func layOut(_ textView: NSTextView, in scrollView: NSScrollView, wraps: Bool) {
    scrollView.hasHorizontalScroller = !wraps
    textView.isHorizontallyResizable = !wraps
    let width = scrollView.contentSize.width
    textView.textContainer?.widthTracksTextView = wraps
    textView.textContainer?.containerSize = NSSize(
      width: wraps ? width : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    if wraps {
      textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
      let y = scrollView.contentView.bounds.minY
      scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
      scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    textView.sizeToFit()
  }

  /// The latest inputs: applied now, or (the stream alone, too soon) at the next gap, or
  /// (hidden) once shown again.
  func receive(_ inputs: Inputs, shown: Bool) {
    latest = inputs
    isShown = shown
    guard shown else {
      needsCatchUp = true
      return
    }
    let streamOnly =
      inputs.pieces == store.pieces && (inputs.gate.flatMap { $0.isEmpty ? nil : $0 }) == store.gate
    if streamOnly, !needsCatchUp {
      let wait = lastApply + Self.streamGap - ProcessInfo.processInfo.systemUptime
      if wait > 0 {
        guard !isApplyPending else { return }
        isApplyPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
          MainActor.assumeIsolated {
            self?.isApplyPending = false
            self?.applyLatest()
          }
        }
        return
      }
    }
    applyLatest()
  }

  private func applyLatest() {
    guard let latest, isShown else { return }
    needsCatchUp = false
    lastApply = ProcessInfo.processInfo.systemUptime
    let wasAtBottom = isAtBottom
    let anchor = wasAtBottom ? nil : firstVisible()
    let oldLast = store.pieces.last?.id
    isEditing = true
    defer { isEditing = false }
    let edit = store.update(pieces: latest.pieces, streaming: latest.streaming, gate: latest.gate)
    guard edit.changed else { return }
    // The human just spoke (a send, a decision): follow, wherever he had scrolled to.
    let sent = latest.pieces.last.map { $0.id != oldLast && Self.isSent($0.content) } ?? false
    if wasAtBottom || sent {
      scrollToEnd()
      if sent, isReadingUp { setReadingUp(false, after: nil) }
    } else if let anchor, edit.deletedFront > 0 || edit.insertedFront > 0 {
      restore(anchor, edit: edit)
    }
  }

  static func isSent(_ content: MicaTranscript.Content) -> Bool {
    switch content {
    case .submission, .decision, .editorContext: true
    default: false
    }
  }

  /// Jump to Latest.
  func follow() {
    isEditing = true
    scrollToEnd()
    isEditing = false
    isReadingUp = false
    onFollowChange?(false, nil)
  }

  var isAtBottom: Bool {
    let height = scrollView.documentView?.frame.height ?? 0
    return scrollView.contentView.bounds.maxY >= height - Self.followSlack
  }

  /// The panel lays the body out at `frame`. Following, it stays at its end: the panel is
  /// built at zero size, so its first layout is where it opens (item 124321), and a
  /// shorter pane (a growing approval card) would otherwise cover the end. Held, it stays
  /// where the human left it.
  func setFrame(_ frame: CGRect) {
    guard frame != scrollView.frame else { return }
    guard !isReadingUp else {
      scrollView.frame = frame
      return
    }
    isEditing = true
    defer { isEditing = false }
    scrollView.frame = frame
    if let container = textView.textContainer {
      textView.layoutManager?.ensureLayout(for: container)
    }
    scrollToEnd()
  }

  /// To the foot, keeping how far it is scrolled sideways.
  private func scrollToEnd() {
    let clip = scrollView.contentView
    let x = clip.bounds.minX
    textView.scrollToEndOfDocument(nil)
    guard clip.bounds.minX != x else { return }
    clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
    scrollView.reflectScrolledClipView(clip)
  }

  /// The human scrolled: held while he is off the bottom, following once he is back at it.
  @objc private func boundsChanged(_ note: Notification) {
    guard !isEditing else { return }
    let reading = !isAtBottom
    guard isReadingUp != reading else { return }
    setReadingUp(reading, after: reading ? latest?.pieces.last?.id : nil)
  }

  /// Sets the held state now and tells the container on the next turn, outside the
  /// scroll that changed it; a state overtaken meanwhile (Jump to Latest, which tells at
  /// once) isn't told late.
  private func setReadingUp(_ reading: Bool, after last: Int?) {
    isReadingUp = reading
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.isReadingUp == reading else { return }
        self.onFollowChange?(reading, last)
      }
    }
  }

  // MARK: Keeping a reader's place

  /// The first visible character, and how far the view's top is below its line's top.
  func firstVisible() -> (index: Int, offset: CGFloat)? {
    guard let layout = textView.layoutManager, let container = textView.textContainer,
      textView.textStorage?.length ?? 0 > 0
    else { return nil }
    let visible = textView.visibleRect
    let origin = textView.textContainerOrigin
    let point = NSPoint(x: visible.minX - origin.x, y: visible.minY - origin.y)
    let glyph = layout.glyphIndex(for: point, in: container)
    let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    return (layout.characterIndexForGlyph(at: glyph), visible.minY - (line.minY + origin.y))
  }

  /// Puts the anchor's character back at the view's top after an edit before it.
  private func restore(_ anchor: (index: Int, offset: CGFloat), edit: PlainTranscriptStorage.Edit) {
    place(
      PlainTranscriptStorage.shifted(
        anchor: anchor.index, deleted: edit.deletedFront, inserted: edit.insertedFront),
      offset: anchor.offset)
  }

  /// Scrolls the line fragment holding a character to the view's top, `offset` below
  /// it, keeping how far it is scrolled sideways.
  func place(_ index: Int, offset: CGFloat) {
    guard let layout = textView.layoutManager, let length = textView.textStorage?.length, length > 0
    else { return }
    let index = min(index, length - 1)
    let glyph = layout.glyphIndexForCharacter(at: index)
    let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let y = max(0, line.minY + textView.textContainerOrigin.y + offset)
    scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.minX, y: y))
    scrollView.reflectScrolledClipView(scrollView.contentView)
  }
}
