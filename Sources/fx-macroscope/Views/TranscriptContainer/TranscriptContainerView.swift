import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol
import Observation

/// The transcript, all AppKit (macs-1 of the Finder look, 29 Nov: built once, in AppKit):
/// the static rows (`StaticTranscriptController`), the transcript As Text over them while
/// that mode is on (`PlainTranscriptPanelView`), each with its own Jump to Latest capsule,
/// and the note a reveal leaves. The pane's body (`AgentPaneBodyView`, AppKit too) puts it
/// above the composer; nothing in here is SwiftUI.
///
/// - **One pane:** it is built for one pane and never changes it; a pane swapped in place
///   gets a new container (`AgentPaneBodyView`), so a new transcript, not the old
///   one's rows, place and held state.
/// - **The rows stay alive under As Text,** hidden and not drawn, so a switch back is
///   instant and keeps their scroll; the text body is built only while shown.
/// - **Hidden** (`setShown`, the pane's `paneShown`): neither body does view work.
/// - **The working cog** is the rows' cog size (`setCogSide`, item 131522); the rows take
///   it shown or hidden.
/// - **Torn down** (`tearDown`), it saves the rows' place for the conversation
///   (`TranscriptPlaces`), which the next transcript built for it finds again.
/// - **Copy Whole Transcript** (Edit menu) reads this pane's text, wired onto the window
///   it is in.
@MainActor
final class TranscriptContainerView: NSView {
  /// How long a reveal's note stays.
  static let noteSeconds: TimeInterval = 4
  /// The capsules' and the note's distance from the transcript's edges.
  static let inset: CGFloat = 12

  let pane: ProtocolPane
  let rows: StaticTranscriptController
  let handle = StaticTranscriptHandle()
  /// The transcript As Text, while that mode is on.
  private(set) var text: PlainTranscriptPanelView?
  private let rowsCapsule = TranscriptJumpCapsule()
  private let textCapsule = TranscriptJumpCapsule()
  private let note = TranscriptNoteView()
  private var noteGeneration = 0
  private var isShown = true
  /// Held: the human scrolled up from the live end by hand (the human 8 Nov); the rows report it.
  /// Scrolling back to the bottom, his own send, or Jump to Latest follows again.
  private(set) var isHeld = false
  /// The last entry's id when the rows were held, for the capsule's count.
  private var heldAfter: Int?
  /// The As Text body's own held state and count: the rows keep theirs underneath it.
  private(set) var isTextHeld = false
  private var textHeldAfter: Int?
  private var isTornDown = false

  init(pane: ProtocolPane) {
    self.pane = pane
    rows = StaticTranscriptController(pane: pane)
    super.init(frame: .zero)
    handle.controller = rows
    addSubview(rows.scrollView)
    for view in [rowsCapsule, textCapsule, note] as [NSView] {
      view.isHidden = true
      addSubview(view)
    }
    rowsCapsule.onClick = { [weak self] in self?.handle.follow() }
    textCapsule.onClick = { [weak self] in self?.text?.controller.follow() }
    rows.onNote = { [weak self] text in self?.showNote(text) }
    rows.onFollowChange = { [weak self] held, after in
      guard let self else { return }
      isHeld = held
      heldAfter = after
      updateCapsules()
    }
    applyMode()
    rows.start()
    observe()
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  /// The pane is shown again or hidden.
  func setShown(_ shown: Bool) {
    guard shown != isShown else { return }
    isShown = shown
    rows.setShown(shown && !isText)
    text?.controller.setShown(shown)
  }

  /// The rows' cog size, `RowSlot.cog(_:)` at the sidebar's icon size.
  func setCogSide(_ side: CGFloat) {
    rows.setCogSide(side)
  }

  /// Saves the rows' place; the container is going away. Once.
  func tearDown() {
    guard !isTornDown else { return }
    isTornDown = true
    rows.savePlace()
  }

  private var isText: Bool { pane.transcriptView.mode == .text }

  /// Watches the mode and the entries (the capsules' counts); `onChange` comes before the
  /// change, so it asks for a main-queue turn, which reads, applies and watches again.
  private func observe() {
    withObservationTracking {
      _ = pane.transcriptView.mode
      _ = pane.transcript.entries
    } onChange: { [weak self] in
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self, !self.isTornDown else { return }
          self.applyMode()
          self.observe()
        }
      }
    }
  }

  /// Rendered or As Text: the rows hidden (not drawn, out of the accessibility tree) while
  /// the text is in front, the text body built when it comes and dropped when it goes.
  private func applyMode() {
    let isText = isText
    rows.isTextMode = isText
    rows.setShown(isShown && !isText)
    rows.scrollView.isHidden = isText
    if isText, text == nil {
      let panel = PlainTranscriptPanelView(pane: pane)
      panel.controller.setShown(isShown)
      panel.controller.onFollowChange = { [weak self] held, after in
        guard let self else { return }
        isTextHeld = held
        textHeldAfter = after
        updateCapsules()
      }
      addSubview(panel, positioned: .above, relativeTo: rows.scrollView)
      text = panel
      needsLayout = true
    } else if !isText, let panel = text {
      panel.removeFromSuperview()
      text = nil
      isTextHeld = false
      textHeldAfter = nil
    }
    updateCapsules()
  }

  /// Each capsule shows while its body is held and in front, with how many entries
  /// arrived since.
  private func updateCapsules() {
    let ids = pane.transcript.entries.map(\.id)
    let showsRows = isHeld && !isText
    rowsCapsule.isHidden = !showsRows
    if showsRows { rowsCapsule.setNew(TranscriptFollow.newCount(ids, after: heldAfter)) }
    let showsText = isTextHeld && text != nil
    textCapsule.isHidden = !showsText
    if showsText { textCapsule.setNew(TranscriptFollow.newCount(ids, after: textHeldAfter)) }
    needsLayout = true
  }

  /// The note a reveal leaves when it can't reach its call (the Auditor's "Show in
  /// Transcript" and "Show in Tool Calls"), at the top for a few seconds, fading out.
  private func showNote(_ text: String) {
    noteGeneration += 1
    let generation = noteGeneration
    note.setText(text)
    note.alphaValue = 1
    note.isHidden = false
    needsLayout = true
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.noteSeconds) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.noteGeneration == generation else { return }
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.25
          self.note.animator().alphaValue = 0
        } completionHandler: { [weak self] in
          MainActor.assumeIsolated {
            guard let self, self.noteGeneration == generation else { return }
            self.note.isHidden = true
          }
        }
      }
    }
  }

  override func layout() {
    super.layout()
    rows.scrollView.frame = bounds
    text?.frame = bounds
    let inset = Self.inset
    for capsule in [rowsCapsule, textCapsule] where !capsule.isHidden {
      let size = capsule.fittingSize
      capsule.frame = CGRect(
        x: bounds.maxX - inset - size.width, y: bounds.maxY - inset - size.height,
        width: size.width, height: size.height)
    }
    if !note.isHidden {
      let size = note.fitting(width: bounds.width - 2 * inset)
      note.frame = CGRect(
        x: bounds.midX - size.width / 2, y: inset, width: size.width, height: size.height)
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // The coordinator keys by window; the window going away removes the registration.
    guard let window else { return }
    TranscriptCopyCoordinator.shared.wire({ [weak self] in self?.pane.transcriptText }, to: window)
  }
}

/// Jump to Latest: a capsule over the transcript's bottom-trailing corner while it is held,
/// with how many entries arrived since.
@MainActor
final class TranscriptJumpCapsule: NSView {
  var onClick: (() -> Void)?
  private let background = NSVisualEffectView()
  private let button = NSButton()
  private var new = -1

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    background.material = .popover
    background.blendingMode = .withinWindow
    background.state = .active
    background.wantsLayer = true
    background.layer?.masksToBounds = true
    background.layer?.borderWidth = 1
    background.layer?.borderColor = NSColor.separatorColor.cgColor
    addSubview(background)
    button.isBordered = false
    button.setButtonType(.momentaryChange)
    button.image = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)
    button.imagePosition = .imageLeading
    button.font = StaticTranscriptStyle.secondary
    button.contentTintColor = .labelColor
    button.target = self
    button.action = #selector(clicked)
    button.toolTip = "Jump to the latest message and follow it again"
    addSubview(button)
    setNew(0)
  }

  required init?(coder: NSCoder) { nil }

  /// How many entries arrived since it was held.
  func setNew(_ count: Int) {
    guard count != new else { return }
    new = count
    button.title = TranscriptFollow.capsuleTitle(new: count)
    button.setAccessibilityLabel(count > 0 ? "Jump to latest, \(count) new" : "Jump to latest")
    invalidateIntrinsicContentSize()
  }

  var title: String { button.title }

  @objc private func clicked() { onClick?() }

  override var fittingSize: NSSize {
    let size = button.intrinsicContentSize
    return NSSize(width: ceil(size.width) + 20, height: ceil(size.height) + 10)
  }

  override func layout() {
    super.layout()
    background.frame = bounds
    background.layer?.cornerRadius = bounds.height / 2
    button.frame = bounds.insetBy(dx: 10, dy: 5)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    effectiveAppearance.performAsCurrentDrawingAppearance {
      background.layer?.borderColor = NSColor.separatorColor.cgColor
    }
  }
}

/// The note a reveal leaves, in a capsule at the transcript's top.
@MainActor
final class TranscriptNoteView: NSView {
  private let background = NSVisualEffectView()
  private let label = NSTextField(wrappingLabelWithString: "")

  init() {
    super.init(frame: .zero)
    background.material = .popover
    background.blendingMode = .withinWindow
    background.state = .active
    background.wantsLayer = true
    background.layer?.masksToBounds = true
    addSubview(background)
    label.font = NSFont.preferredFont(forTextStyle: .callout)
    label.alignment = .center
    addSubview(label)
  }

  required init?(coder: NSCoder) { nil }

  var text: String { label.stringValue }

  func setText(_ text: String) { label.stringValue = text }

  /// Its size at most `width` wide.
  func fitting(width: CGFloat) -> NSSize {
    let room = max(0, width - 24)
    label.preferredMaxLayoutWidth = room
    let size = label.sizeThatFits(NSSize(width: room, height: .greatestFiniteMagnitude))
    return NSSize(width: ceil(min(size.width, room)) + 24, height: ceil(size.height) + 12)
  }

  override func layout() {
    super.layout()
    background.frame = bounds
    background.layer?.cornerRadius = min(bounds.height / 2, 14)
    label.frame = bounds.insetBy(dx: 12, dy: 6)
  }
}
