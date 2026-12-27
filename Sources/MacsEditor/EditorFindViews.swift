import AppKit
import EditorCore

/// Find's keys (v1.95.0), each checked against the menu bar's (`EditorFindTests`). The
/// pane answers them (`performKeyEquivalent`) while its editor is the one showing, as ⌘S.
package enum EditorFindKey: CaseIterable {
  case find, findAndReplace, useSelectionForFind, useSelectionForReplace
  case next, previous, matchCase, wholeWord, regex

  var title: String {
    switch self {
    case .find: "Find"
    case .findAndReplace: "Find and Replace"
    case .useSelectionForFind: "Use Selection for Find"
    case .useSelectionForReplace: "Use Selection for Replace"
    case .next: "Find Next"
    case .previous: "Find Previous"
    case .matchCase: "Match Case"
    case .wholeWord: "Whole Words"
    case .regex: "Regular Expression"
    }
  }

  var key: Character {
    switch self {
    case .find, .findAndReplace: "f"
    case .useSelectionForFind, .useSelectionForReplace: "e"
    case .next, .previous: "g"
    case .matchCase: "c"
    case .wholeWord: "w"
    case .regex: "r"
    }
  }

  var modifiers: NSEvent.ModifierFlags {
    switch self {
    case .find, .useSelectionForFind, .next: .command
    case .useSelectionForReplace, .previous: [.command, .shift]
    case .findAndReplace, .matchCase, .wholeWord, .regex: [.command, .option]
    }
  }

  /// The key as the menus write it, e.g. "⌥⌘C", for the toggles' help.
  var symbols: String {
    var text = ""
    if modifiers.contains(.option) { text += "⌥" }
    if modifiers.contains(.shift) { text += "⇧" }
    text += "⌘"
    return text + String(key).uppercased()
  }

  /// The key `event` presses, if it is one of find's.
  package static func key(for event: NSEvent) -> EditorFindKey? {
    allCases.first { EditorKeyEquivalent.matches(event, key: $0.key, modifiers: $0.modifiers) }
  }

  /// Does what the key says to `find`.
  @MainActor package func perform(_ find: EditorFind) {
    switch self {
    case .find: find.show()
    case .findAndReplace: find.show(replace: true)
    case .useSelectionForFind: find.useSelectionForFind()
    case .useSelectionForReplace: find.useSelectionForReplace()
    case .next: Task { await find.next() }
    case .previous: Task { await find.previous() }
    case .matchCase: find.toggleMatchCase()
    case .wholeWord: find.toggleWholeWord()
    case .regex: find.toggleRegex()
    }
  }
}

/// The find bar, as small as it can be: the query (red, its fault on hover, while it's no
/// pattern), "3 of 17", the toggles, previous and next, Done; with replacing, a second
/// row: the replacement, Replace and All. Esc closes it. AppKit (macs-5): it observes
/// `find` and redraws itself; the pane hides it while find is closed.
@MainActor
package final class EditorFindBarView: NSView {
  private let find: EditorFind
  private let query = EditorBarField(placeholder: "Find")
  private let status = editorBarLabel(monospacedDigits: true)
  private let matchCase: EditorFindToggle
  private let wholeWord: EditorFindToggle
  private let regex: EditorFindToggle
  private let previous: EditorBarButton
  private let next: EditorBarButton
  private let replacement = EditorBarField(placeholder: "Replace")
  private let replace: EditorBarButton
  private let all: EditorBarButton
  private var replaceRow = NSStackView()
  private var focusRequest: Int
  private var isTornDown = false

  package init(find: EditorFind) {
    self.find = find
    focusRequest = find.focusRequest
    matchCase = EditorFindToggle("Aa", key: .matchCase) { find.toggleMatchCase() }
    wholeWord = EditorFindToggle("W", key: .wholeWord) { find.toggleWholeWord() }
    regex = EditorFindToggle(".*", key: .regex) { find.toggleRegex() }
    previous = EditorBarButton(symbol: "chevron.left", help: "Find Previous (⇧⌘G)") {
      Task { await find.previous() }
    }
    next = EditorBarButton(symbol: "chevron.right", help: "Find Next (⌘G)") {
      Task { await find.next() }
    }
    replace = EditorBarButton(title: "Replace") { Task { await find.replaceCurrent() } }
    all = EditorBarButton(title: "All") { Task { _ = await find.replaceAll() } }
    super.init(frame: .zero)
    build()
    editorObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Stops its observing: the pane is going.
  package func tearDown() { isTornDown = true }

  private func build() {
    let find = self.find
    query.onChange = { find.query = $0 }
    query.onSubmit = {
      find.writeFindPasteboard()
      Task { await find.next() }
    }
    query.onCancel = { find.hide() }
    replacement.onChange = { find.replacement = $0 }
    replacement.onSubmit = { Task { await find.replaceCurrent() } }
    replacement.onCancel = { find.hide() }
    for field in [query, replacement] {
      field.setContentHuggingPriority(.init(1), for: .horizontal)
      field.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    }
    let done = EditorBarButton(title: "Done") { find.hide() }
    let findRow = editorBarRow([
      query, status, matchCase, wholeWord, regex, previous, next, done,
    ])
    replaceRow = editorBarRow([replacement, replace, all])
    let rows = NSStackView(views: [findRow, replaceRow])
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 4
    findRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    replaceRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    editorBarPin(rows, in: self)
  }

  private func apply() {
    query.show(text: find.query, invalid: find.error != nil)
    query.toolTip = find.error
    status.stringValue = find.status
    matchCase.show(on: find.options.matchCase)
    wholeWord.show(on: find.options.wholeWord)
    regex.show(on: find.options.regex)
    previous.isEnabled = !find.matches.isEmpty
    next.isEnabled = !find.matches.isEmpty
    replaceRow.isHidden = !find.isReplacing
    let replacementError = find.replacementError
    replacement.show(text: find.replacement, invalid: replacementError != nil)
    replacement.toolTip = replacementError
    replace.isEnabled = find.current != nil && replacementError == nil
    all.isEnabled = !find.matches.isEmpty && replacementError == nil
    if find.focusRequest != focusRequest {
      focusRequest = find.focusRequest
      query.focusSoon()
    }
  }

  override package func cancelOperation(_ sender: Any?) { find.hide() }
}

/// One of the find bar's toggles: its letters, bold and white on the accent colour while
/// on.
@MainActor
private final class EditorFindToggle: NSButton {
  private let label: String
  private let key: EditorFindKey
  private let onPress: () -> Void

  init(_ label: String, key: EditorFindKey, onPress: @escaping () -> Void) {
    self.label = label
    self.key = key
    self.onPress = onPress
    super.init(frame: .zero)
    isBordered = false
    bezelStyle = .regularSquare
    wantsLayer = true
    layer?.cornerRadius = 4
    target = self
    action = #selector(press)
    setAccessibilityLabel(key.title)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    show(on: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func show(on: Bool) {
    let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
    attributedTitle = NSAttributedString(
      string: " \(label) ",
      attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: size, weight: on ? .bold : .regular),
        .foregroundColor: on ? NSColor.white : NSColor.secondaryLabelColor,
      ])
    layer?.backgroundColor = on ? NSColor.controlAccentColor.cgColor : nil
    toolTip = "\(key.title) (\(key.symbols)): \(on ? "on" : "off")"
    setAccessibilityValue(on ? "on" : "off")
  }

  @objc private func press() { onPress() }
}

/// The brief sign that a move to the next or previous match went round past an end: a
/// symbol on a material for 0.6 s, then it fades. It takes no clicks; the pane centres it
/// over the text.
@MainActor
package final class EditorFindWrapSignView: NSView {
  private let find: EditorFind
  private let backing = NSVisualEffectView()
  private let symbol = NSImageView()
  private var wraps: Int
  private var generation = 0
  private var isTornDown = false

  package init(find: EditorFind) {
    self.find = find
    wraps = find.wraps
    super.init(frame: .zero)
    backing.material = .popover
    backing.blendingMode = .withinWindow
    backing.state = .active
    backing.wantsLayer = true
    backing.layer?.cornerRadius = 14
    backing.layer?.masksToBounds = true
    symbol.image = NSImage(
      systemSymbolName: "arrow.trianglehead.2.clockwise", accessibilityDescription: nil)
    symbol.symbolConfiguration = .init(pointSize: 40, weight: .semibold)
    symbol.contentTintColor = .secondaryLabelColor
    addSubview(backing)
    addSubview(symbol)
    alphaValue = 0
    setAccessibilityElement(false)
    editorObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  package func tearDown() { isTornDown = true }

  override package var intrinsicContentSize: NSSize {
    let image = symbol.intrinsicContentSize
    return NSSize(width: image.width + 36, height: image.height + 36)
  }

  override package func layout() {
    super.layout()
    backing.frame = bounds
    let image = symbol.intrinsicContentSize
    symbol.frame = NSRect(
      x: (bounds.width - image.width) / 2, y: (bounds.height - image.height) / 2,
      width: image.width, height: image.height)
  }

  override package func hitTest(_ point: NSPoint) -> NSView? { nil }

  private func apply() {
    let wraps = find.wraps
    guard wraps != self.wraps else { return }
    self.wraps = wraps
    flash()
  }

  private func flash() {
    generation += 1
    let generation = self.generation
    alphaValue = 1
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(600))
      guard let self, self.generation == generation else { return }
      // The completion-handler form: in this async closure, the trailing-closure call would
      // pick the SDK's async overload.
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = 0.25
          context.timingFunction = CAMediaTimingFunction(name: .easeOut)
          self.animator().alphaValue = 0
        }, completionHandler: nil)
    }
  }
}
