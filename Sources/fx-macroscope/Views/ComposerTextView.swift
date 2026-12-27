import AppKit
import MicroProtocol
import SwiftUI

/// The composer's text (M1, backlog `20261123004528`, the human 23 Nov): a text view in a
/// scroll view. It grows with its text up to `maxLines`, as SwiftUI's vertical `TextField`
/// did, and past that the wheel and the trackpad scroll it, with a scroller; the
/// `TextField` stopped growing there but neither scrolled nor showed one.
///
/// What the field did, it keeps: a bare Return (or Enter) sends (`onSubmit`), unless an
/// input method is composing; the text view's own key monitor breaks the line for a Return
/// with a modifier (`ComposerNSTextView.takesReturn`, `ComposerReturnKey`), in the composer
/// and in the question card's answer box alike (175512); Tab moves the keyboard on rather than typing a
/// tab; plain text only, with no smart quotes or dashes (commands are typed here).
///
/// On a line starting with `/`, in its first two words, Tab opens the completion list
/// instead (item 125656, `SlashCompletion`); while the list is open, Escape closes it, and
/// only the next Escape reaches Interrupt.
struct ComposerTextView: NSViewRepresentable {
  @Binding var text: String
  /// Whether its text view holds the keyboard: set by the view, read by the composer.
  @Binding var focused: Bool
  /// Bumped to ask for the keyboard (the composer's `takeFocus`); one not yet in a window
  /// takes it on arrival.
  let focusRequest: Int
  let placeholder: String
  var maxLines = 10
  /// The agent's slash commands and their arguments (`hello.ui`), for Tab's completion list;
  /// nil before the hello, or from an older MICA (FXMacroscope's own commands still complete).
  var slashUI: MicaHelloUI? = nil
  let onSubmit: () -> Void
  /// ⌥Return's first call, where the composer queues a new message instead of breaking the
  /// line: true when it took the key. Nil (the answer box): ⌥Return always breaks the line.
  var optionReturn: (() -> Bool)? = nil

  static var font: NSFont { NSFont.preferredFont(forTextStyle: .body) }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = ComposerScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    scroll.verticalScrollElasticity = .none
    let textView = ComposerNSTextView(usingTextLayoutManager: true)
    textView.frame = NSRect(origin: .zero, size: scroll.contentSize)
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(
      width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
    textView.textContainer?.lineFragmentPadding = 0
    textView.textContainerInset = .zero
    textView.drawsBackground = false
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    // Spelling follows the system, as SwiftUI's field editor did (arch, 23 Nov): the
    // underlines on, autocorrect as System Settings has it.
    textView.isContinuousSpellCheckingEnabled = true
    textView.isAutomaticSpellingCorrectionEnabled = NSSpellChecker.isAutomaticSpellingCorrectionEnabled
    textView.font = Self.font
    textView.textColor = .labelColor
    textView.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor]
    textView.string = text
    textView.delegate = context.coordinator
    textView.onFocusChange = { [weak coordinator = context.coordinator] has in
      // A turn later: the keyboard can move inside a view update (a field removed).
      DispatchQueue.main.async { coordinator?.parent.focused = has }
    }
    textView.setAccessibilityPlaceholderValue(placeholder)
    textView.optionReturn = optionReturn
    scroll.documentView = textView
    context.coordinator.textView = textView
    context.coordinator.handledRequest = focusRequest
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = scroll.documentView as? ComposerNSTextView else { return }
    if textView.string != text, !textView.hasMarkedText() {
      // Replaced from outside (a send clearing it, a recall, a returned draft): the
      // typing undos hold ranges in the old text, so they go, as a field editor's did
      // when its editing ended; ⌘Z would otherwise replay them on the new text.
      textView.forgetUndos()
      textView.string = text
    }
    let enabled = context.environment.isEnabled
    if textView.isEditable != enabled {
      textView.isEditable = enabled
      textView.textColor = enabled ? .labelColor : .secondaryLabelColor
    }
    textView.setAccessibilityPlaceholderValue(placeholder)
    textView.optionReturn = optionReturn
    if focusRequest != context.coordinator.handledRequest {
      context.coordinator.handledRequest = focusRequest
      textView.takeKeyboard()
    }
  }

  /// As tall as its text at the width offered, from one line to `maxLines`.
  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: NSScrollView, context: Context
  ) -> CGSize? {
    guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
    let height = ComposerTextMetrics.fieldHeight(
      of: text, width: width, font: Self.font, maxLines: maxLines)
    return CGSize(width: width, height: height)
  }

  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: ComposerTextView
    weak var textView: ComposerNSTextView?
    var handledRequest = 0

    init(_ parent: ComposerTextView) { self.parent = parent }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      if parent.text != textView.string { parent.text = textView.string }
    }

    /// The composer keeps its own undos (`ComposerNSTextView.ownUndos`).
    func undoManager(for view: NSTextView) -> UndoManager? {
      (view as? ComposerNSTextView)?.ownUndos
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.insertNewline(_:)):
        // A bare Return or Enter (`takesReturn` has taken the ones with modifiers).
        guard !textView.hasMarkedText() else { return false }
        parent.onSubmit()
        return true
      case #selector(NSResponder.insertTab(_:)):
        if let composer = textView as? ComposerNSTextView, composer.onCommandWord {
          composer.complete(nil)
        } else {
          textView.window?.selectNextKeyView(nil)
        }
        return true
      case #selector(NSResponder.insertBacktab(_:)):
        textView.window?.selectPreviousKeyView(nil)
        return true
      case #selector(NSResponder.cancelOperation(_:)):
        // An open completion list takes Escape first: the text view's own Escape closes it.
        if let composer = textView as? ComposerNSTextView, composer.completionListOpen {
          return false
        }
        // Otherwise Escape opens no new completion list: it is passed up the responder
        // chain, and never offered to the window's buttons. Only Command-period
        // interrupts or denies (061834).
        _ = textView.nextResponder?.tryToPerform(selector, with: nil)
        return true
      case #selector(NSResponder.complete(_:)):
        // F5 and ⌥Esc reach it too: only a command line has a list to open.
        return (textView as? ComposerNSTextView)?.onCommandWord != true
      default:
        return false
      }
    }

    func textView(
      _ textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange,
      indexOfSelectedItem index: UnsafeMutablePointer<Int>?
    ) -> [String] {
      let caret = textView.selectedRange().location
      let found = SlashCompletion.candidates(in: textView.string, caret: caret, ui: parent.slashUI)
      (textView as? ComposerNSTextView)?.completionListOpen = !found.isEmpty
      return found
    }
  }
}

/// The composer's scroll view: its own class, so tests and the window's views can find it.
final class ComposerScrollView: NSScrollView {}

/// The composer's text view: it tells the composer when it gains or loses the keyboard,
/// and takes the keyboard asked for before it was in a window as soon as it is in one.
final class ComposerNSTextView: NSTextView {
  var onFocusChange: ((Bool) -> Void)?
  private var wantsKeyboard = false
  /// The completion list is showing: Escape closes it rather than interrupting.
  var completionListOpen = false
  /// See `ComposerTextView.optionReturn`.
  var optionReturn: (() -> Bool)?
  /// The local key monitor of the Return rule: set while the view is in a window. A local
  /// monitor, because ⌘Return reaches a button's key equivalent before `keyDown`.
  /// `nonisolated(unsafe)` so `deinit` can remove it; only the main thread touches it.
  nonisolated(unsafe) private var returnMonitor: Any?

  deinit { if let returnMonitor { NSEvent.removeMonitor(returnMonitor) } }

  /// Breaks the line for a Return with ⌥, ⇧, ⌃ or ⌘ (`ComposerReturnKey`), when this view
  /// is its window's first responder and the event is that window's; true when it took the
  /// key (the monitor then swallows it). A bare Return is left for the delegate's submit,
  /// and marked text for the input method. ⌥Return goes to `optionReturn` first.
  func takesReturn(_ event: NSEvent) -> Bool {
    guard let window, event.window === window, window.firstResponder === self, isEditable,
      ComposerReturnKey.insertsNewline(
        keyCode: event.keyCode, modifiers: event.modifierFlags, hasMarkedText: hasMarkedText())
    else { return false }
    if ComposerReturnKey.queuesAsNew(
      keyCode: event.keyCode, modifiers: event.modifierFlags, hasMarkedText: hasMarkedText()),
      optionReturn?() == true
    { return true }
    insertNewlineIgnoringFieldEditor(nil)
    return true
  }

  private func updateReturnMonitor() {
    if window == nil {
      if let returnMonitor { NSEvent.removeMonitor(returnMonitor) }
      returnMonitor = nil
    } else if returnMonitor == nil {
      returnMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self else { return event }
        let took = MainActor.assumeIsolated { self.takesReturn(event) }
        return took ? nil : event
      }
    }
  }
  /// The composer's own undos, apart from the window's, as a field editor's were: the
  /// delegate hands it out (`undoManager(for:)`), and `forgetUndos` clears it.
  let ownUndos = UndoManager()

  /// The caret is in a command line's first or second word, with nothing selected: Tab
  /// completes there.
  var onCommandWord: Bool {
    let selection = selectedRange()
    return selection.length == 0 && !hasMarkedText()
      && SlashCompletion.word(in: string, caret: selection.location) != nil
  }

  /// A command line's word, `/` included, from its start to its end; the text view's own
  /// word elsewhere.
  override var rangeForUserCompletion: NSRange {
    let selection = selectedRange()
    guard selection.length == 0,
      let word = SlashCompletion.word(in: string, caret: selection.location)
    else { return super.rangeForUserCompletion }
    return word.range
  }

  /// The list closes with a final insertion, whether a pick, a cancel or a typed key.
  override func insertCompletion(
    _ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool
  ) {
    super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: flag)
    if flag { completionListOpen = false }
  }

  /// Takes the window's keyboard now, or on arrival in a window.
  func takeKeyboard() {
    guard let window else {
      wantsKeyboard = true
      return
    }
    wantsKeyboard = false
    if window.firstResponder !== self { window.makeFirstResponder(self) }
  }

  /// Drops this view's undos, before its text is replaced from outside: they hold ranges
  /// in the text being replaced. They are its own (`ownUndos`), so other controls' undos
  /// stay. Removing them by target from the window's manager missed them: under the app's
  /// event loop the typing's undos are registered against AppKit's own objects.
  func forgetUndos() {
    breakUndoCoalescing()
    ownUndos.removeAllActions()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    updateReturnMonitor()
    if wantsKeyboard, window != nil { takeKeyboard() }
  }

  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { onFocusChange?(true) }
    return became
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned { onFocusChange?(false) }
    return resigned
  }
}

extension View {
  /// The placeholder over a `ComposerTextView` (the composer's and the answer box's), drawn
  /// while it is empty and never taking a click.
  func composerPlaceholder(_ text: String, shown: Bool) -> some View {
    overlay(alignment: .topLeading) {
      if shown {
        Text(text)
          .font(.body)
          .foregroundStyle(Color(nsColor: .placeholderTextColor))
          .lineLimit(1)
          .allowsHitTesting(false)
      }
    }
  }
}

/// The composer field's height: its text laid out at a width, in whole lines, from one
/// line to `maxLines` (past which it scrolls).
///
/// SwiftUI asks at every layout pass, so each answer is kept (115118): the same text at
/// the same width and font is laid out once, and a font's line height is worked out once.
@MainActor
enum ComposerTextMetrics {
  private struct FontKey: Hashable {
    let name: String
    let size: CGFloat

    init(_ font: NSFont) {
      name = font.fontName
      size = font.pointSize
    }
  }

  private struct TextKey: Hashable {
    let text: String
    let width: CGFloat
    let font: FontKey
  }

  /// The answers kept, emptied when full: a composer has one text at a time.
  private static let keptTexts = 64
  private static var lineHeights: [FontKey: CGFloat] = [:]
  private static var textHeights: [TextKey: CGFloat] = [:]
  private static let lineLayout = NSLayoutManager()
  /// How many times text was laid out, for the tests.
  private(set) static var layouts = 0

  /// One line of `font`, as a text view sets it.
  static func lineHeight(_ font: NSFont) -> CGFloat {
    let key = FontKey(font)
    if let kept = lineHeights[key] { return kept }
    let height = ceil(lineLayout.defaultLineHeight(for: font))
    lineHeights[key] = height
    return height
  }

  /// The height of `text` wrapped at `width` (no padding), a trailing newline's empty line
  /// included; at least one line.
  static func textHeight(of text: String, width: CGFloat, font: NSFont) -> CGFloat {
    let key = TextKey(text: text, width: width, font: FontKey(font))
    if let kept = textHeights[key] { return kept }
    if textHeights.count >= keptTexts { textHeights.removeAll(keepingCapacity: true) }
    let height = layOut(text, width: width, font: font)
    textHeights[key] = height
    return height
  }

  private static func layOut(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
    layouts += 1
    let storage = NSTextStorage(string: text, attributes: [.font: font])
    let layout = NSLayoutManager()
    let container = NSTextContainer(
      size: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)
    layout.ensureLayout(for: container)
    return max(ceil(layout.usedRect(for: container).height), lineHeight(font))
  }

  /// The field's height: the text's, capped at `maxLines` lines.
  static func fieldHeight(of text: String, width: CGFloat, font: NSFont, maxLines: Int) -> CGFloat {
    min(textHeight(of: text, width: width, font: font), lineHeight(font) * CGFloat(max(maxLines, 1)))
  }
}
