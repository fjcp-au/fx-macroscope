import AppKit
import MacsTerminal
import MicroProtocol
import SwiftUI

// The shell composer (macs-8; fx-agents-arch's
// `docs/2026-11-29-shell-composer-and-working-cog-design.md`, backlog 054421): a one-line
// field under each shell's terminal, in the main column, a side slot and a pop-out window.
// Return runs its line in that shell, as `$ line` typed in the agent's composer would, by
// the same path; a leading `$` shares it (`$$`). No wire change.

/// The shell composer's words.
enum ShellComposerWords {
  static func placeholder(shell: String) -> String {
    "Run in shell \(shell) ($ to share with the agent)"
  }
  static let busy = "Keys go to the running command"
  static let ended = "The agent has ended"
  static let queued = "Queued: runs when the agent is next waiting"
}

/// The ↑/↓ walk over one shell's sent lines, shell-style: ↑ enters at the newest and steps
/// back, holding at the oldest; ↓ steps forward, and past the newest gives back the line as
/// it was when the walk began. Nil when the key belongs to the field: nothing sent yet, or
/// ↓ while not walking.
struct ShellComposerWalk {
  private(set) var index: Int?
  private var draft = ""

  mutating func step(up: Bool, lines: [String], current: String) -> String? {
    if up {
      guard !lines.isEmpty else { return nil }
      let next = index.map { max($0 - 1, 0) } ?? (lines.count - 1)
      if index == nil { draft = current }
      index = next
      return lines[min(next, lines.count - 1)]
    }
    guard let index else { return nil }
    if index + 1 < lines.count {
      self.index = index + 1
      return lines[index + 1]
    }
    self.index = nil
    return draft
  }

  mutating func reset() {
    index = nil
    draft = ""
  }
}

/// What a shell composer shows: its placeholder and whether it takes a line.
struct ShellComposerLook: Equatable {
  let placeholder: String
  let enabled: Bool

  init(shell: String, busy: Bool, agentEnded: Bool) {
    if agentEnded {
      placeholder = ShellComposerWords.ended
      enabled = false
    } else if busy {
      placeholder = ShellComposerWords.busy
      enabled = false
    } else {
      placeholder = ShellComposerWords.placeholder(shell: shell)
      enabled = true
    }
  }
}

/// The queued line a shell composer is waiting on (its "Queued" note). The harness's send
/// returns no id, so the composer takes as its own the first new entry from this client
/// whose text is the line it sent; the note clears when that entry leaves the queue, or
/// the shell's command starts.
struct ShellComposerQueued: Equatable {
  /// The line as sent (`$ ls`).
  let line: String
  /// The harness queue's ids when it was sent: an entry among them isn't this one.
  let known: Set<String>
  /// The harness entry taken as this line's, once seen.
  private(set) var claimed: String?

  init(line: String, known: Set<String>) {
    self.line = line
    self.known = known
  }

  /// Whether the note still shows, given the harness's queue (nil on the transcript's own
  /// path, then `localQueue`), whether the shell is busy and whether MICA is at its
  /// prompt; claims the entry on the way. An entry never claimed by the prompt was drained
  /// before the harness's summary listed it: the note goes then, so it can't stick.
  mutating func stillQueued(
    harness: [MicaQueuedLine]?, localQueue: [String], busy: Bool, atPrompt: Bool = false
  ) -> Bool {
    if busy { return false }
    guard let harness else { return localQueue.contains(line) }
    if let claimed { return harness.contains { $0.id == claimed } }
    if let entry = harness.first(where: {
      !known.contains($0.id) && !$0.isFromAnotherClient && $0.text == line
    }) {
      claimed = entry.id
      return true
    }
    return !atPrompt
  }
}

/// The shell composer in SwiftUI's shell views, dressed as the agent's composer (tour
/// finding 98, item 135232): its AppKit field (`ShellComposerField`) in the same card,
/// filled while focused, on the same bar. It is as tall as its content, so the terminal
/// above it takes the rest of the column (finding 97).
struct ShellComposer: View {
  let pane: ProtocolPane
  let name: String
  @State private var focused = false

  var body: some View {
    ShellComposerField(pane: pane, name: name, focused: $focused)
      .composerCard(focused: focused, emergency: pane.transcript.emergency)
      .padding(12)
      .frame(maxWidth: .infinity)
      .background(.bar)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// The composer's AppKit view (`ShellComposerNSView`) in SwiftUI, reporting its focus.
struct ShellComposerField: NSViewRepresentable {
  let pane: ProtocolPane
  let name: String
  @Binding var focused: Bool

  func makeNSView(context: Context) -> ShellComposerNSView {
    let view = ShellComposerNSView()
    updateNSView(view, context: context)
    return view
  }

  func updateNSView(_ view: ShellComposerNSView, context: Context) {
    let focused = $focused
    view.onFocus = { if focused.wrappedValue != $0 { focused.wrappedValue = $0 } }
    view.show(pane: pane, name: name)
  }

  /// Its own height, never a share of the column's: without it the view stretched, and the
  /// terminal above it got half the column (finding 97).
  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: ShellComposerNSView, context: Context
  ) -> CGSize? {
    CGSize(width: proposal.width ?? 0, height: nsView.intrinsicContentSize.height)
  }

  static func dismantleNSView(_ view: ShellComposerNSView, coordinator: ()) {
    view.tearDown()
  }
}

/// The composer's field: it says when it takes the focus, so the card can fill.
final class ShellComposerTextField: NSTextField {
  var onFocus: ((Bool) -> Void)?

  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { onFocus?(true) }
    return became
  }
}

/// The composer's field and its note, laid out by frame; its height is its own
/// (`intrinsicContentSize`), the note's line only while a sent line waits. It draws no
/// bezel, ring or background: the card around it (`ShellComposer`) is its look.
final class ShellComposerNSView: NSView, NSTextFieldDelegate {
  let field = ShellComposerTextField()
  /// Told when the field takes or loses the focus.
  var onFocus: ((Bool) -> Void)? {
    didSet { field.onFocus = onFocus }
  }
  private let note = NSTextField(labelWithString: ShellComposerWords.queued)
  private weak var pane: ProtocolPane?
  private var name = ""
  /// Bumped on each new pane or shell, so an old observation stops.
  private var generation = 0
  private var isTornDown = false
  private var walk = ShellComposerWalk()
  private var queued: ShellComposerQueued?

  private static let inset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
  private static let noteGap: CGFloat = 2

  init() {
    super.init(frame: .zero)
    field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    field.isBezeled = false
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.cell?.wraps = false
    field.cell?.isScrollable = true
    field.delegate = self
    note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    note.textColor = .secondaryLabelColor
    note.isHidden = true
    addSubview(field)
    addSubview(note)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows shell `name` of `pane`'s agent; a new shell starts with an empty field.
  func show(pane: ProtocolPane, name: String) {
    guard pane !== self.pane || name != self.name else { return }
    self.pane = pane
    self.name = name
    generation += 1
    walk.reset()
    queued = nil
    field.stringValue = ""
    let current = generation
    paneObserve({ [weak self] in
      guard let self else { return true }
      return self.isTornDown || self.generation != current
    }) { [weak self] in self?.apply() }
  }

  func tearDown() {
    isTornDown = true
  }

  private var busy: Bool { pane?.shells.shell(name)?.busy ?? false }

  /// Reads what the composer shows (and so observes it).
  private func apply() {
    guard let pane else { return }
    let look = ShellComposerLook(
      shell: pane.shells.displayName(name), busy: busy,
      agentEnded: !pane.transcript.isRunning)
    field.placeholderString = look.placeholder
    field.isEnabled = look.enabled
    let harness = pane.queuesInHarness ? pane.harnessQueue.lines : nil
    let stillQueued =
      queued?.stillQueued(
        harness: harness, localQueue: pane.transcript.queuedMessages, busy: busy,
        atPrompt: pane.transcript.gate == .prompt) ?? false
    if !stillQueued { queued = nil }
    if note.isHidden == stillQueued {
      note.isHidden = !stillQueued
      invalidateIntrinsicContentSize()
      needsLayout = true
    }
  }

  private func send() {
    guard let pane else { return }
    let text = field.stringValue
    let known = Set(pane.harnessQueue.lines.map(\.id))
    switch pane.runInShell(text, shell: name) {
    case .refused:
      return
    case .sent:
      queued = nil
    case .queued(let line):
      queued = ShellComposerQueued(line: line, known: known)
    }
    field.stringValue = ""
    walk.reset()
    apply()
  }

  // MARK: NSTextFieldDelegate

  func controlTextDidEndEditing(_ notification: Notification) {
    onFocus?(false)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      send()
      return true
    case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
      let up = selector == #selector(NSResponder.moveUp(_:))
      let lines = pane?.shellHistory[name] ?? []
      guard let line = walk.step(up: up, lines: lines, current: field.stringValue) else {
        return false
      }
      field.stringValue = line
      textView.setSelectedRange(NSRange(location: (line as NSString).length, length: 0))
      return true
    default:
      return false
    }
  }

  // MARK: Layout

  private var fieldHeight: CGFloat { field.intrinsicContentSize.height }
  private var noteHeight: CGFloat { note.isHidden ? 0 : note.intrinsicContentSize.height }

  override var intrinsicContentSize: NSSize {
    let inset = Self.inset
    let noteSpace = note.isHidden ? 0 : Self.noteGap + noteHeight
    return NSSize(
      width: NSView.noIntrinsicMetric,
      height: inset.top + fieldHeight + noteSpace + inset.bottom)
  }

  override var isFlipped: Bool { true }

  override func layout() {
    super.layout()
    let inset = Self.inset
    let width = max(bounds.width - inset.left - inset.right, 0)
    field.frame = NSRect(x: inset.left, y: inset.top, width: width, height: fieldHeight)
    note.frame = NSRect(
      x: inset.left, y: field.frame.maxY + Self.noteGap, width: width, height: noteHeight)
  }
}
