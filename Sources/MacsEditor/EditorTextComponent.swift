import AppKit
import EditorCore
import MicroProtocol
@_spi(Plugins) import STTextView
import STPluginNeon
import SwiftUI
import TreeSitterResource

// The one small part of the code that draws and edits an editor's text (fx-agents-arch's
// `editor-sessions-design.md`, "The Mac's editor"). Everything else (the session, the
// document, the merge's choices, the rows) knows nothing of how text is drawn.
//
// **STTextView** (TextKit 2; GPL v3, fine for the human for now) with its line numbers, the
// current line marked and an undo history of its own (find is ours: `EditorFind`);
// **Neon** through STTextView-Plugin-Neon for Tree-sitter highlighting, the grammar
// chosen by the file's extension (`EditorLanguage`). Nothing else imports either: a
// switch to another text view (NSTextView with Neon, say) touches only this file:
// `EditorTextComponent` (the editable text), `EditorTextController` (find, focus) and
// `EditorTextBuilder` (a configured view, also drawing the merge view's sides).

/// What the editor view asks of the text beyond its content: find, the focus.
@MainActor
package final class EditorTextController {
  package init() { find.sharedFind = .macFindPasteboard }

  fileprivate weak var textView: EditorTextView? {
    didSet {
      if textView !== oldValue {
        connectFind()
        followHeadings()
      }
    }
  }

  deinit {
    if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
  }

  /// The pane's find (v1.95.0): its bar, its matches, its keys.
  package let find = EditorFind()
  /// Where the caret is, for the header (v1.96.0).
  package let caret = EditorCaret()
  /// ⌘J's bar (v1.96.0).
  package let jump = EditorJump()
  /// Told the selection as it moves while the text holds the keyboard in its window:
  /// the editor context's (v1.103.0, `ViewerSession.selection`).
  package var selectionChanged: (@MainActor (NSRange) -> Void)?
  /// Told where the selection went when the text changed while another view held the
  /// keyboard (the file's agent's edits, typing in another window): the change moved it,
  /// so a stored selection that came from this view follows it (084231).
  package var selectionMoved: (@MainActor (NSRange) -> Void)?

  /// The bar of headings over a Markdown file's text (macs-7, `HeadingPath`).
  package let headingPath = HeadingPathModel()
  /// Whether the text is Markdown, so the bar follows its headings.
  package var showsHeadingPath = false {
    didSet { if showsHeadingPath != oldValue { followHeadings() } }
  }
  /// The clip view's scrolls, while the bar follows them.
  nonisolated(unsafe) private var scrollObserver: (any NSObjectProtocol)?

  /// Follows the text's scrolls for the bar, or stops: no Markdown, no bar.
  private func followHeadings() {
    if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    scrollObserver = nil
    guard showsHeadingPath, let textView, let clip = textView.enclosingScrollView?.contentView else {
      headingPath.set(headings: [])
      headingPath.show(through: nil, scrolled: false)
      return
    }
    clip.postsBoundsChangedNotifications = true
    scrollObserver = NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.updateHeadingPath() }
    }
    headingsChanged()
  }

  /// The text changed: its headings again, at most once a moment (each reading builds the
  /// whole text), so a run of typing costs one.
  private func headingsChangedSoon() {
    guard showsHeadingPath else { return }
    headingsTask?.cancel()
    headingsTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.headingsDelay)
      guard !Task.isCancelled else { return }
      self?.headingsChanged()
    }
  }

  private var headingsTask: Task<Void, Never>?
  /// How long typing rests before the headings are read again.
  static let headingsDelay: Duration = .milliseconds(150)

  /// The headings again, then the path.
  package func headingsChanged() {
    guard showsHeadingPath, let textView else { return }
    headingPath.set(headings: MarkdownHeadings.headings(in: textView.plainText as NSString))
    updateHeadingPath()
  }

  /// The path through the heading over the line just under the bar.
  package func updateHeadingPath() {
    guard showsHeadingPath, let textView else { return }
    let top = textView.topLine(under: HeadingPath.barHeight)
    headingPath.show(
      through: top.offset.flatMap { HeadingPath.current(in: headingPath.headings, at: $0) },
      scrolled: top.scrolled)
  }

  /// A click on the bar: heading `ordinal`'s line goes just under it, the caret to its
  /// start, with a flash.
  package func goToHeading(_ ordinal: Int) {
    guard let textView, headingPath.headings.indices.contains(ordinal) else { return }
    let text = textView.plainText as NSString
    let start = min(headingPath.headings[ordinal].key, text.length)
    var lineStart = 0
    var lineEnd = 0
    var contentsEnd = 0
    text.getLineStart(
      &lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
    let line = NSRange(location: lineStart, length: contentsEnd - lineStart)
    textView.window?.makeFirstResponder(textView)
    textView.textSelection = NSRange(location: start, length: 0)
    textView.scrollToTop(line, below: HeadingPath.barHeight)
    textView.flash(line)
    updateCaret()
    updateHeadingPath()
  }

  /// Selects, centres and flashes `place` (⌘J, a link's line); false while there's no
  /// text to show it in.
  @discardableResult
  package func reveal(_ place: EditorPlace) -> Bool {
    guard let textView else { return false }
    let landing = EditorPlaces.landing(place, in: textView.plainText as NSString)
    textView.window?.makeFirstResponder(textView)
    textView.textSelection = landing.select
    textView.centre(landing.select, onlyNearEdges: false)
    textView.flash(landing.flash)
    updateCaret()
    return true
  }

  /// The character offset of the first visible line's start (under the heading path's
  /// bar when it shows), for the place kept as the editor closes; nil with no text view,
  /// or at the top.
  package func topLineOffset() -> Int? {
    guard let textView else { return nil }
    let top = textView.topLine(under: showsHeadingPath ? HeadingPath.barHeight : 0)
    return top.scrolled ? top.offset : nil
  }

  /// Scrolls the line holding `offset` to the top (under the heading path's bar when it
  /// shows): the editor opening where the file was left. False while there's no text to
  /// show it in.
  @discardableResult
  package func scrollToLine(at offset: Int) -> Bool {
    guard let textView else { return false }
    let text = textView.plainText as NSString
    guard text.length > 0 else { return false }
    var lineStart = 0
    var lineEnd = 0
    var contentsEnd = 0
    text.getLineStart(
      &lineStart, end: &lineEnd, contentsEnd: &contentsEnd,
      for: NSRange(location: min(max(offset, 0), text.length), length: 0))
    textView.scrollToTop(
      NSRange(location: lineStart, length: contentsEnd - lineStart),
      below: showsHeadingPath ? HeadingPath.barHeight : 0)
    updateHeadingPath()
    return true
  }

  /// The header's position, from the text view's selection. With the keyboard, the
  /// selection is told (`selectionChanged`); without it, after a change to the text, the
  /// place it moved to (`selectionMoved`).
  private func updateCaret(textChanged: Bool = false) {
    guard let textView else {
      caret.position = nil
      return
    }
    let position = EditorPlaces.position(
      textView.plainText as NSString, selection: textView.textSelection)
    if caret.position != position { caret.position = position }
    if textView.window?.firstResponder === textView {
      selectionChanged?(textView.textSelection)
    } else if textChanged {
      selectionMoved?(textView.textSelection)
    }
  }

  /// Points find at the text view: reading and selecting its text, highlighting the
  /// matches in it and in the scroller, replacing as undoable edits.
  private func connectFind() {
    guard let textView else {
      find.text = nil
      return
    }
    textView.textChanged = { [weak self, weak textView] in
      self?.find.textChanged()
      self?.updateCaret(textChanged: true)
      self?.headingsChangedSoon()
      let note = textView?.endings.note
      if self?.caret.lineEndings != note { self?.caret.lineEndings = note }
    }
    textView.selectionChanged = { [weak self] in self?.updateCaret() }
    updateCaret()
    caret.lineEndings = textView.endings.note
    find.text = EditorFind.Text(
      string: { [weak textView] in textView?.plainText ?? "" },
      selection: { [weak textView] in textView?.textSelection ?? NSRange(location: 0, length: 0) },
      select: { [weak textView] range in textView?.selectFound(range) },
      highlight: { [weak textView] matches, positions, current in
        textView?.showFound(matches, positions: positions, current: current)
      },
      replace: { [weak textView] range, text, name in
        guard let textView, textView.isEditable else { return false }
        textView.apply(
          .init(range: range, text: text,
            selection: NSRange(location: range.location, length: (text as NSString).length)),
          named: name)
        return true
      },
      canEdit: { [weak textView] in textView?.isEditable ?? false },
      focusText: { [weak self] in _ = self?.focus() })
  }

  /// Points the controller at a text view made without SwiftUI (tests).
  package func attachForTests(_ textView: EditorTextView) { self.textView = textView }

  /// Puts the cursor in the text; false when there is no text view in a window yet.
  @discardableResult
  package func focus() -> Bool {
    guard let textView, let window = textView.window else { return false }
    return window.makeFirstResponder(textView)
  }

  /// The text as drawn, for tests.
  package var drawnText: String? { textView?.plainText }
  /// The cursor (or selection) as drawn, for tests.
  package var selection: NSRange? { textView?.textSelection }
  /// Whether the text takes typing, for tests.
  package var isEditable: Bool? { textView?.isEditable }
}

extension EditorLanguage {
  /// Whether the editor colours this language. Markdown stays plain: Neon's highlighter
  /// applies a late result to text that has changed, and macOS aborts the app (103302).
  package var isHighlighted: Bool { self != .markdown }

  fileprivate var treeSitter: TreeSitterLanguage {
    switch self {
    case .bash: .bash
    case .c: .c
    case .cpp: .cpp
    case .csharp: .csharp
    case .css: .css
    case .go: .go
    case .html: .html
    case .java: .java
    case .javascript: .javascript
    case .json: .json
    case .markdown: .markdown
    case .php: .php
    case .python: .python
    case .ruby: .ruby
    case .rust: .rust
    case .sql: .sql
    case .swift: .swift
    case .toml: .toml
    case .typescript: .typescript
    case .yaml: .yaml
    }
  }
}

/// An editor's text: shows `document`'s, hands the writer's typing to it, and applies
/// the changes it is told of in place, so the cursor and scroll stay. Read only unless
/// `editable` (the document's `canEdit`, passed in so SwiftUI redraws when it changes).
package struct EditorTextComponent: NSViewRepresentable {
  package let document: EditorDocument
  package let controller: EditorTextController
  package let editable: Bool
  /// The document's other views (another window's), kept in step with this one.
  package var peers: EditorPeers? = nil
  /// Whether long lines wrap at the view's width (View › Wrap Lines); off, they run on and
  /// the text scrolls sideways.
  package var wraps = false

  package init(
    document: EditorDocument, controller: EditorTextController, editable: Bool,
    peers: EditorPeers? = nil, wraps: Bool = false
  ) {
    self.document = document
    self.controller = controller
    self.editable = editable
    self.peers = peers
    self.wraps = wraps
  }

  package func makeCoordinator() -> Coordinator { Coordinator(document: document, peers: peers) }

  package func makeNSView(context: Context) -> NSScrollView {
    let (scroll, textView) = EditorTextBuilder.make()
    let coordinator = context.coordinator
    coordinator.attach(textView)
    textView.setEditable(editable)
    textView.setWraps(wraps)
    controller.textView = textView
    controller.showsHeadingPath = EditorLanguage(path: document.path) == .markdown
    return scroll
  }

  package func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let textView = context.coordinator.textView else { return }
    if textView.isEditable != editable { textView.setEditable(editable) }
    textView.setWraps(wraps)
    controller.textView = textView
    controller.showsHeadingPath = EditorLanguage(path: document.path) == .markdown
  }

  package static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
    coordinator.detach()
  }

  /// Keeps the text view and the document in step. Usable without SwiftUI (`attach`),
  /// which is how the tests drive it.
  @MainActor
  // `@preconcurrency`: STTextView calls its delegate on the main thread, but its
  // protocol isn't marked so.
  package final class Coordinator: NSObject, @preconcurrency STTextViewDelegate {
    let document: EditorDocument
    private(set) weak var textView: EditorTextView?
    /// Set while this side changes the text (the process's changes, a replacement), so
    /// the delegate doesn't take them for typing.
    private var applying = false
    /// The edit under way: its span in the text before it, taken as it begins.
    private var pending: NSRange?
    /// The language highlighted, once the document's path is known.
    private(set) var language: EditorLanguage?
    private var highlighted = false
    /// The document's views, this one among them (v1.98.0).
    let peers: EditorPeers

    init(document: EditorDocument, peers: EditorPeers? = nil) {
      self.document = document
      self.peers = peers ?? EditorPeers()
    }

    /// The text's undo history (STTextView's): an editor's, not the window's, shared
    /// by the document's views.
    var undo: UndoManager? { textView?.undoManager }

    /// The views' shared history; nil for the first view, which then uses its own.
    package func undoManager(for textView: STTextView) -> UndoManager? { peers.undo }

    /// Whether the text has the keyboard in the key window.
    var isFocused: Bool {
      guard let textView, let window = textView.window else { return false }
      return window.isKeyWindow && window.firstResponder === textView
    }

    /// Shows the document's text in `textView` and follows both from now on.
    func attach(_ textView: EditorTextView) {
      self.textView = textView
      textView.textDelegate = self
      // STTextView holds its delegate weakly; the text view keeps this alive instead (it
      // holds the text view weakly, so there's no cycle).
      textView.owner = self
      // Another view's history, if one shows the document already: joining mustn't
      // wipe it.
      let sharing = !peers.coordinators.isEmpty
      peers.join(self)
      replace(with: document.text, keepsHistory: sharing)
    }

    /// The view goes: the document's other views carry on without it.
    func detach() { peers.leave(self) }

    /// Highlighting, once: the grammar for the document's file, when it has one.
    private func highlightOnce() {
      guard !highlighted, let textView, !document.path.isEmpty else { return }
      highlighted = true
      guard let language = EditorLanguage(path: document.path) else { return }
      self.language = language
      guard language.isHighlighted else { return }
      textView.addPlugin(
        NeonPlugin(theme: EditorTextBuilder.theme, language: language.treeSitter))
    }

    /// The caret moved, or the selection changed: the header follows.
    package func textViewDidChangeSelection(_ notification: Notification) {
      textView?.selectionChanged?()
      sendSelectionSoon()
    }

    /// The writer's selection goes up (`editor-select`, v1.104.0), so the process holds
    /// it and the file's agent's editor context is the one on screen: once the caret has
    /// stopped for a moment, and only from the view with the keyboard.
    private func sendSelectionSoon() {
      guard !applying, document.isWriter, isFocused || peers.coordinators.count == 1 else { return }
      selectionTask?.cancel()
      selectionTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: Self.selectionDelay)
        guard !Task.isCancelled, let self, let textView = self.textView else { return }
        let range = textView.textSelection
        self.document.select(EditorSpan(from: range.location, to: NSMaxRange(range)))
      }
    }

    /// The text came (the editor opened, or its whole text was replaced): its place goes
    /// up at once, not when the caret first moves, so the file's agent hears from the
    /// editor as it opens (MICA counts the editor open from its first frame; 084231).
    /// From the same view as `sendSelectionSoon`, and never twice for one place.
    private func sendSelectionNow() {
      guard !applying, document.isWriter, isFocused || peers.coordinators.count == 1,
        let textView
      else { return }
      selectionTask?.cancel()
      let range = textView.textSelection
      document.select(EditorSpan(from: range.location, to: NSMaxRange(range)))
    }

    private var selectionTask: Task<Void, Never>?
    /// How long the caret rests before its place goes up.
    static let selectionDelay: Duration = .milliseconds(300)

    /// A reader's text takes no typing; this side's own changes always go in.
    package func textView(
      _ textView: STTextView, shouldChangeTextIn affectedCharRange: NSTextRange,
      replacementString: String?
    ) -> Bool {
      applying || document.canEdit
    }

    package func textView(
      _ textView: STTextView, willChangeTextIn affectedCharRange: NSTextRange,
      replacementString: String
    ) {
      guard !applying else { return }
      pending = NSRange(affectedCharRange, in: textView.textContentManager)
    }

    /// Typing (or undo, a paste, a replace-all): the edited span, as one change against
    /// the text before it.
    package func textView(
      _ textView: STTextView, didChangeTextIn affectedCharRange: NSTextRange,
      replacementString: String
    ) {
      guard !applying, let range = pending else { return }
      pending = nil
      let change = EditorChange(
        from: range.location, to: NSMaxRange(range), text: replacementString)
      defer {
        let view = textView as? EditorTextView
        view?.refreshVisuals()
        view?.textChanged?()
      }
      if document.edit([change]) {
        peers.typed([change], by: self)
      } else {
        // Not taken (the text is read only now, or out of step): show the document's
        // again, once this edit has finished.
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.replace(with: self.document.text)
        }
      }
    }

    /// The process's changes (the disk, another Mac's or the phone's writer), or
    /// (`echo`) this document's typing in another window, in order, in place: the cursor
    /// moves with its text, and the scroll stays. The process's changes leave the history
    /// unfit for the text, so it's cleared; an echo's are in the shared history already.
    /// `select` (an undo pressed here, made in the other view): the changed text is
    /// selected and shown.
    ///
    /// A growing file is followed (20 Nov, the human: a transcript written as he speaks): when
    /// the view was scrolled to its bottom (a text that fits counts), it scrolls to the new
    /// end; otherwise the scroll stays where it was. The cursor doesn't decide: scrolling
    /// up to reread leaves it at the end, and the next append mustn't jump back down
    /// (the transcript's own rule: it follows, or holds where the human put it).
    func apply(_ changes: [EditorChange], echo: Bool = false, select: Bool = false) {
      guard let textView else { return }
      var selection = textView.textSelection
      let origin = textView.enclosingScrollView?.contentView.bounds.origin
      let follows = !echo && !select && Self.isAtBottom(textView)
      applying = true
      textView.undoManager?.disableUndoRegistration()
      for change in changes {
        textView.replaceCharacters(
          in: NSRange(location: change.from, length: change.to - change.from), with: change.text)
        selection = Self.moved(selection, by: change)
        textView.refreshVisuals()
      }
      textView.undoManager?.enableUndoRegistration()
      applying = false
      let length = textView.textContentManager.length
      let location = min(selection.location, length)
      textView.textSelection = NSRange(
        location: location, length: min(selection.length, length - location))
      if follows { scrollToEnd(textView) } else { keep(origin, in: textView) }
      // The history's offsets no longer fit the text.
      if !echo { textView.undoManager?.removeAllActions() }
      if select, let last = changes.last {
        let changed = NSRange(location: last.from, length: (last.text as NSString).length)
        if NSMaxRange(changed) <= textView.textContentManager.length {
          textView.textSelection = changed
          textView.centre(changed, onlyNearEdges: true)
        }
      }
      textView.textChanged?()
    }

    /// The file's agent's changes (`editor-changes` with `origin: "conversation"`,
    /// v1.104.0), in this view, the writer's: one undo group, "Conversation Edit", so ⌘Z
    /// takes them back like any edit (the undo goes up as the writer's own change). The
    /// cursor moves with its text and the scroll stays, as for any change from elsewhere;
    /// the history is kept.
    func applyConversation(_ changes: [EditorChange]) {
      guard let textView, let undo = textView.undoManager else {
        apply(changes)
        return
      }
      var selection = textView.textSelection
      let origin = textView.enclosingScrollView?.contentView.bounds.origin
      applying = true
      undo.beginUndoGrouping()
      for change in changes {
        textView.replaceCharacters(
          in: NSRange(location: change.from, length: change.to - change.from), with: change.text)
        selection = Self.moved(selection, by: change)
        textView.refreshVisuals()
      }
      undo.setActionName(Self.conversationEditName)
      undo.endUndoGrouping()
      applying = false
      let length = textView.textContentManager.length
      let location = min(selection.location, length)
      textView.textSelection = NSRange(
        location: location, length: min(selection.length, length - location))
      keep(origin, in: textView)
      textView.textChanged?()
    }

    /// Whether the view is scrolled to its bottom (a text that fits has nowhere further to go,
    /// so it is at its bottom too).
    static func isAtBottom(_ textView: EditorTextView) -> Bool {
      guard let clip = textView.enclosingScrollView?.contentView else { return false }
      return clip.bounds.maxY >= clip.documentRect.maxY - 1
    }

    /// The undo group's name: the Edit menu reads "Undo Conversation Edit".
    static let conversationEditName = "Conversation Edit"

    /// The file's agent selected `span` (`editor-selection` with `origin:
    /// "conversation"`): it's selected and shown.
    func selectFromConversation(_ span: EditorSpan) {
      guard let textView, span.to <= textView.textContentManager.length else { return }
      let range = NSRange(location: span.from, length: span.to - span.from)
      applying = true
      textView.textSelection = range
      applying = false
      textView.centre(range, onlyNearEdges: true)
    }

    /// Where `selection` goes when `change` is made before, after or around it.
    static func moved(_ selection: NSRange, by change: EditorChange) -> NSRange {
      let delta = (change.text as NSString).length - (change.to - change.from)
      var start = selection.location
      var end = NSMaxRange(selection)
      if change.to <= start {
        start += delta
        end += delta
      } else if change.from < start {
        start = change.from + (change.text as NSString).length
        end = max(start, end + delta)
      } else if change.from < end {
        end = max(start, end + delta)
      }
      return NSRange(location: start, length: end - start)
    }

    /// A whole new text: the cursor and scroll kept where they fit, the history afresh
    /// (unless `keepsHistory`: a view joining others, its text theirs).
    func replace(with text: String, keepsHistory: Bool = false) {
      guard let textView else { return }
      defer {
        highlightOnce()
        sendSelectionNow()
      }
      guard textView.plainText != text else { return }
      let selection = textView.textSelection
      let origin = textView.enclosingScrollView?.contentView.bounds.origin
      applying = true
      textView.text = text
      applying = false
      textView.refreshVisuals()
      let length = (text as NSString).length
      let location = min(selection.location, length)
      textView.textSelection = NSRange(
        location: location, length: min(selection.length, length - location))
      keep(origin, in: textView)
      if !keepsHistory { textView.undoManager?.removeAllActions() }
      textView.textChanged?()
    }

    /// Lays the text out, then scrolls to its end (sideways it stays).
    private func scrollToEnd(_ textView: EditorTextView) {
      guard let scroll = textView.enclosingScrollView else { return }
      textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
      textView.layoutSubtreeIfNeeded()
      let clip = scroll.contentView
      let end = NSPoint(x: clip.bounds.origin.x, y: clip.documentRect.maxY - clip.bounds.height)
      clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: end, size: clip.bounds.size)).origin)
      scroll.reflectScrolledClipView(clip)
    }

    /// Lays the text out (which would scroll the cursor into view), then scrolls back to
    /// `origin`, as far as the new text allows.
    private func keep(_ origin: NSPoint?, in textView: EditorTextView) {
      guard let origin, let scroll = textView.enclosingScrollView else { return }
      textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
      textView.layoutSubtreeIfNeeded()
      let clip = scroll.contentView
      clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
      scroll.reflectScrolledClipView(clip)
    }
  }
}

/// An editor's text for an AppKit pane (macs-5): what `EditorTextComponent` does, without
/// SwiftUI. The pane puts `scrollView` in its content, calls `update` as the document's
/// `canEdit` or the wrap setting changes, and `detach` as it goes.
@MainActor
package final class EditorTextHost {
  package let scrollView: NSScrollView
  private let textView: EditorTextView
  private let coordinator: EditorTextComponent.Coordinator
  private let controller: EditorTextController
  private var isDetached = false

  package init(
    document: EditorDocument, controller: EditorTextController, editable: Bool,
    peers: EditorPeers? = nil, wraps: Bool = false
  ) {
    let (scroll, textView) = EditorTextBuilder.make()
    scrollView = scroll
    self.textView = textView
    self.controller = controller
    coordinator = EditorTextComponent.Coordinator(document: document, peers: peers)
    coordinator.attach(textView)
    textView.setEditable(editable)
    textView.setWraps(wraps)
    controller.textView = textView
    controller.showsHeadingPath = EditorLanguage(path: document.path) == .markdown
  }

  /// The document's `canEdit` and View › Wrap Lines, as they are now.
  package func update(editable: Bool, wraps: Bool) {
    guard !isDetached else { return }
    if textView.isEditable != editable { textView.setEditable(editable) }
    textView.setWraps(wraps)
    controller.textView = textView
    controller.showsHeadingPath =
      EditorLanguage(path: coordinator.document.path) == .markdown
  }

  /// Lets the document go: the pane is going.
  package func detach() {
    guard !isDetached else { return }
    isDetached = true
    coordinator.detach()
  }
}

/// One side of the merge view: a text, read only, its differences tinted, the one in
/// hand scrolled into view. AppKit (macs-5): the merge view calls `update` as its state
/// changes.
@MainActor
package final class EditorMergeSideView {
  package let scrollView: NSScrollView
  private let textView: EditorTextView
  /// The difference in hand last scrolled to.
  private var focus: NSRange?

  /// `path` is the file's, for its highlighting.
  package init(path: String = "") {
    let (scroll, textView) = EditorTextBuilder.make()
    scrollView = scroll
    self.textView = textView
    textView.setEditable(false)
    textView.allowsUndo = false
    if let language = EditorLanguage(path: path), language.isHighlighted {
      textView.addPlugin(
        NeonPlugin(theme: EditorTextBuilder.theme, language: language.treeSitter))
    }
  }

  /// Shows `text` with `tints`; scrolls to `focus` when it changes.
  package func update(text: String, tints: [EditorTint], focus: NSRange?) {
    if textView.plainText != text {
      textView.text = text
      textView.refreshVisuals()
    }
    textView.tints = tints
    if let focus, focus != self.focus {
      self.focus = focus
      let length = (text as NSString).length
      let location = min(focus.location, length)
      textView.scrollRangeToVisible(
        NSRange(location: location, length: min(focus.length, length - location)))
    }
  }
}

/// Makes the text views: the editor's, and the merge view's two sides.
@MainActor
package enum EditorTextBuilder {
  /// The text's font: monospaced, at the transcript's size.
  static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

  /// The plugin's colours, always its dark ones (the app always draws dark, v1.99.0:
  /// each catalogue colour is resolved under the dark appearance by `EditorAppearance`,
  /// so nothing can pick its light variant), and its fonts at the editor's size. Made
  /// each time, so the app's injected resolver is used whenever it was set.
  package static var theme: Theme {
    let base = Theme.default
    var fonts: [String: NSFont] = [:]
    for (token, face) in base.fonts.fonts {
      fonts[token.description] = NSFont(descriptor: face.fontDescriptor, size: font.pointSize) ?? font
    }
    fonts["plain"] = font
    var colors: [String: NSColor] = [:]
    for (token, color) in base.colors.colors {
      colors[token.description] = EditorAppearance.resolve(color)
    }
    return Theme(colors: Theme.Colors(colors: colors), fonts: Theme.Fonts(fonts: fonts))
  }

  /// A scroll view holding an STTextView: line numbers, lines that don't wrap (a long one runs on and the text scrolls sideways; `EditorTextView.setWraps` turns wrapping on), and nothing that changes what's typed (no spelling or grammar checks).
  static func make() -> (NSScrollView, EditorTextView) {
    let scroll = EditorScrollView()
    scroll.clipsToBounds = true
    scroll.wantsLayer = true
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    // The text view paints the background, and the scroll view too, so no gap shows the
    // window's through a resize.
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    scroll.borderType = .noBorder
    let textView = EditorTextView()
    textView.font = font
    // Tabs to 4-column stops, as the caret's column counts them (v1.97.0); it stamps the
    // whole text and what's typed, so no line needs a style of its own.
    textView.defaultParagraphStyle = paragraphStyle
    textView.textColor = .textColor
    textView.backgroundColor = .textBackgroundColor
    // No soft wrap (the human, 17 Nov): the text container stays as wide as the longest line,
    // and the scroll view scrolls sideways (the gutter stays put).
    textView.isHorizontallyResizable = true
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    // Find is our own (`EditorFind`), not the system's bar.
    textView.isIncrementalSearchingEnabled = false
    textView.usesFontPanel = false
    textView.allowsUndo = true
    scroll.documentView = textView
    // After the scroll view holds it: the gutter floats in the scroll view.
    textView.showsLineNumbers = true
    return (scroll, textView)
  }

  /// How much taller each line is than the font's own line height (the human, 16 Nov: a little
  /// more vertical spacing in the editor). The one place it is set: every line's paragraph
  /// style carries it, so the layout, and with it the caret, the selection, the line numbers
  /// and the reveal, follow. The terminal and the viewers are not the editor.
  static let lineHeightMultiple: CGFloat = 1.2

  /// The width of one column of the font.
  static let columnWidth: CGFloat = ("0" as NSString).size(withAttributes: [.font: font]).width

  /// Every line's style: tabs every 4 columns, and the taller lines.
  static let paragraphStyle: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.tabStops = []
    style.defaultTabInterval = columnWidth * CGFloat(EditorVisuals.tabWidth)
    style.lineHeightMultiple = lineHeightMultiple
    return style
  }()
}

/// The editor's scroll view (its own class, so the screenshots can find it). A resize
/// retiles it, and the text view follows the clip view's height (`fillClipView`). Down
/// its right edge, over the scroller, a tick for each match find has found.
package final class EditorScrollView: NSScrollView {
  let ticks = EditorFindTicks()

  package override func tile() {
    super.tile()
    (documentView as? EditorTextView)?.fillClipView()
    if ticks.superview !== self { addSubview(ticks) }
    let width: CGFloat = 8
    var strip = NSRect(x: bounds.maxX - width, y: bounds.minY, width: width, height: bounds.height)
    // A legacy horizontal scroller takes the foot of the vertical one (lines no longer
    // wrap, so it shows for a long line): stop the ticks above it, whichever way up the
    // view is.
    if scrollerStyle == .legacy, let scroller = horizontalScroller, !scroller.isHidden,
      scroller.frame.height > 0
    {
      if scroller.frame.midY > bounds.midY {
        strip.size.height = max(scroller.frame.minY - bounds.minY, 0)
      } else {
        strip.origin.y = scroller.frame.maxY
        strip.size.height = max(bounds.maxY - scroller.frame.maxY, 0)
      }
    }
    ticks.frame = strip
  }
}

/// The matches' places down the whole text, as ticks; clicks go through to the scroller.
final class EditorFindTicks: NSView {
  /// Each match's place, 0 at the top of the text and 1 at its foot.
  var positions: [Double] = [] {
    didSet { if positions != oldValue { needsDisplay = true } }
  }
  /// The current match's place.
  var current: Double? {
    didSet { if current != oldValue { needsDisplay = true } }
  }
  /// The text's share of the view's height: a short file's text stops above the pane's
  /// foot, and its ticks with it.
  var textShare: CGFloat = 1 {
    didSet { if textShare != oldValue { needsDisplay = true } }
  }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard !positions.isEmpty else { return }
    let inset: CGFloat = 4
    let height = max((bounds.height - 2 * inset) * min(max(textShare, 0), 1), 1)
    func tick(_ place: Double, _ color: NSColor, thickness: CGFloat) {
      color.setFill()
      let y = (inset + CGFloat(place) * height - thickness / 2).rounded()
      NSRect(x: 1, y: y, width: bounds.width - 2, height: thickness).fill()
    }
    // Ticks a pixel apart look like one: draw each place once.
    var drawn = Set<Int>()
    for place in positions where drawn.insert(Int(CGFloat(place) * height)).inserted {
      tick(place, EditorTextView.findColor.withAlphaComponent(0.9), thickness: 2)
    }
    if let current { tick(current, EditorTextView.currentFindColor, thickness: 3) }
  }
}

/// The editor's text view: marks the current line while it takes typing, and tints spans
/// (the merge view's) in a layer behind the text.
package final class EditorTextView: STTextView {
  /// Spans to tint (the merge view's differences), each with its colour.
  var tints: [EditorTint] = [] {
    didSet { needsLayout = true }
  }
  /// Holds the tints, behind the text.
  private let tintLayer = EditorTintLayer()
  /// What keeps its text and its document in step, kept alive with it.
  var owner: AnyObject?
  /// Told after every change to the text (typing, an undo, the process's changes).
  var textChanged: (() -> Void)?
  /// Told after every change of the selection, and when the text takes the keyboard.
  var selectionChanged: (() -> Void)?

  package override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { selectionChanged?() }
    return became
  }

  /// The I-beam over the text, and nothing else. STTextView's own reset adds that rect and
  /// then copies the viewport's text and walks it, twice, for `.link` and `.cursor`
  /// attributes, at every reset, and AppKit resets the cursor rects at each step of a
  /// scroll (the 21 Nov sample of a scroll had it on the main thread throughout). The
  /// editor's text carries neither attribute, so the I-beam is all there is to add.
  /// `super` is deliberately not called: past STTextView's is `NSView`'s, which adds none.
  package override func resetCursorRects() {
    iBeam = wantedIBeam
    if let iBeam { addCursorRect(iBeam, cursor: .iBeam) }
  }

  /// The I-beam rect last added: the key the rect is kept by. It depends on the text (the
  /// view's size), on where the editor is scrolled, on the editor's size (a resize moves
  /// what shows without changing the text) and on whether the text can be selected; not
  /// on the text's attributes, which the rect ignores.
  private var iBeam: CGRect?

  private var wantedIBeam: CGRect? {
    Self.iBeamRect(textArea: textArea, isSelectable: isSelectable)
  }

  /// Whether the rect last added is no longer the one wanted.
  var iBeamIsStale: Bool { iBeam != wantedIBeam }

  /// Asks AppKit for a reset when the rect is stale, and only then: called after every
  /// layout, which a text change, a scroll and a resize each bring.
  private func refreshIBeam() {
    if iBeamIsStale { window?.invalidateCursorRects(for: self) }
  }

  /// What shows of the text, in this view's coordinates: the content view's frame (the
  /// text, without the gutter), as far as it is visible.
  var textArea: CGRect {
    let area = contentFrame.intersection(visibleRect)
    return area.isNull ? .zero : area
  }

  /// The I-beam's rect: the text's visible part, when the text can be selected and any of
  /// it shows.
  nonisolated static func iBeamRect(textArea: CGRect, isSelectable: Bool) -> CGRect? {
    isSelectable && !textArea.isEmpty ? textArea : nil
  }

  /// Scrolls `range` to the middle of the view: always, or (`onlyNearEdges`) only when
  /// it's out of view or near the top or bottom.
  func centre(_ range: NSRange, onlyNearEdges: Bool) {
    scrollRangeToVisible(range)
    guard let content = NSTextRange(range, in: textContentManager),
      let frame = textLayoutManager.textSegmentFrame(in: content, type: .standard),
      let clip = enclosingScrollView?.contentView
    else { return }
    let visible = clip.documentVisibleRect
    let nearEdge =
      frame.minY < visible.minY + visible.height / 6 || frame.maxY > visible.maxY - visible.height / 6
    guard !onlyNearEdges || nearEdge else { return }
    let y = (frame.height > visible.height ? frame.minY : frame.midY - visible.height / 2)
    clip.scroll(
      to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: visible.minX, y: y), size: visible.size)).origin)
    enclosingScrollView?.reflectScrolledClipView(clip)
  }

  /// The line `range` starts on, scrolled to `inset` under the view's top (the heading
  /// path's bar), as far as the text lets it.
  func scrollToTop(_ range: NSRange, below inset: CGFloat) {
    scrollRangeToVisible(range)
    guard let content = NSTextRange(NSRange(location: range.location, length: 0), in: textContentManager),
      let frame = textLayoutManager.textSegmentFrame(at: content.location, type: .standard),
      let clip = enclosingScrollView?.contentView
    else { return }
    let visible = clip.documentVisibleRect
    clip.scroll(
      to: clip.constrainBoundsRect(
        NSRect(origin: NSPoint(x: visible.minX, y: frame.minY - inset), size: visible.size)
      ).origin)
    enclosingScrollView?.reflectScrolledClipView(clip)
  }

  /// The UTF-16 offset of the start of the line (paragraph) `inset` under the view's top
  /// (nil: no text there), and whether the text is scrolled from its top. Walks the
  /// layout fragments from the viewport's start, forward or back, rather than hit-testing
  /// a point, which finds nothing between fragments or before the viewport is laid out.
  func topLine(under inset: CGFloat) -> (offset: Int?, scrolled: Bool) {
    guard let clip = enclosingScrollView?.contentView else { return (nil, false) }
    let visible = clip.documentVisibleRect
    let scrolled = visible.minY > 0.5
    let y = visible.minY + inset + 1
    let manager = textLayoutManager
    let documentStart = manager.documentRange.location
    let from = manager.textViewportLayoutController.viewportRange?.location ?? documentStart
    var found: NSTextLocation?
    var startsBelow = false
    manager.enumerateTextLayoutFragments(from: from, options: [.ensuresLayout]) { fragment in
      let frame = fragment.layoutFragmentFrame
      if found == nil, frame.minY > y {
        startsBelow = true
        return false
      }
      found = fragment.rangeInElement.location
      return frame.maxY <= y
    }
    if startsBelow {
      // The viewport starts below the line: walk back to it.
      manager.enumerateTextLayoutFragments(from: from, options: [.reverse, .ensuresLayout]) { fragment in
        found = fragment.rangeInElement.location
        return fragment.layoutFragmentFrame.minY > y
      }
    }
    guard let found else { return (nil, scrolled) }
    return (textContentManager.offset(from: documentStart, to: found), scrolled)
  }

  /// Holds a flash over the text, briefly.
  private let flashLayer = EditorTintLayer()
  /// The flash's colour.
  static let flashColor = NSColor.systemYellow.withAlphaComponent(0.45)

  /// Flashes the lines of `range` (⌘J's line, a link's): full-width, fading in a moment.
  func flash(_ range: NSRange) {
    if flashLayer.superview !== self { addSubview(flashLayer) }
    flashLayer.frame = contentFrame
    flashLayer.subviews = []
    let lines = lineRects(of: range)
    guard !lines.isEmpty else { return }
    let views = lines.map { EditorTintView(frame: $0.integral, color: Self.flashColor) }
    for view in views { flashLayer.addSubview(view) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.6
        for view in views { view.animator().alphaValue = 0 }
      } completionHandler: {
        MainActor.assumeIsolated {
          for view in views { view.removeFromSuperview() }
          _ = self
        }
      }
    }
  }

  /// Whether a flash is showing, for tests.
  var isFlashing: Bool { !flashLayer.subviews.isEmpty }

  /// Full-width rects, one per row, of the lines `range` covers (an empty range: its row).
  private func lineRects(of range: NSRange) -> [CGRect] {
    let length = (plainText as NSString).length
    let clamped = NSRange(
      location: min(range.location, length), length: min(range.length, length - min(range.location, length)))
    guard let textRange = NSTextRange(clamped, in: textContentManager) else { return [] }
    textLayoutManager.ensureLayout(for: textRange)
    let width = contentFrame.width
    var rows: [CGRect] = []
    textLayoutManager.enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) {
      _, frame, _, _ in
      let row = CGRect(x: 0, y: frame.minY, width: width, height: max(frame.height, 1))
      if let last = rows.last, abs(last.minY - row.minY) < 0.5 {
        rows[rows.count - 1] = last.union(row)
      } else {
        rows.append(row)
      }
      return true
    }
    if rows.isEmpty, let caret = textLayoutManager.textSegmentFrame(at: textRange.location, type: .standard) {
      rows.append(CGRect(x: 0, y: caret.minY, width: width, height: caret.height))
    }
    return rows
  }

  // MARK: - Find's highlights (v1.95.0)

  /// Every match's colour, and the current one's.
  static let findColor = NSColor.systemYellow.withAlphaComponent(0.35)
  static let currentFindColor = NSColor.systemOrange.withAlphaComponent(0.6)
  /// The matches find has found, in order, and the current one.
  private(set) var foundRanges: [NSRange] = []
  private(set) var currentFound: NSRange?
  /// Holds the matches' highlights in view, over the tints and behind the text.
  private let findLayer = EditorTintLayer()

  /// Highlights `matches` (only those in view are drawn, so there may be thousands) and
  /// ticks their `positions` beside the scroller.
  func showFound(_ matches: [NSRange], positions: [Double], current: NSRange?) {
    foundRanges = matches
    currentFound = current
    if let ticks = (enclosingScrollView as? EditorScrollView)?.ticks {
      ticks.textShare = frame.height > 0 ? textHeight / frame.height : 1
      ticks.positions = positions
      ticks.current = current.flatMap { found in
        matches.firstIndex(of: found).flatMap { positions.indices.contains($0) ? positions[$0] : nil }
      }
    }
    needsLayout = true
    layoutFound()
  }

  /// Selects a match and scrolls it into view, away from the edges.
  func selectFound(_ range: NSRange) {
    let length = (plainText as NSString).length
    guard NSMaxRange(range) <= length else { return }
    textSelection = range
    centre(range, onlyNearEdges: true)
  }

  /// One view per match in the laid-out viewport (and its margin), never the rest.
  private func layoutFound() {
    if findLayer.superview !== self {
      addSubview(findLayer, positioned: .above, relativeTo: tintLayer.superview === self ? tintLayer : nil)
    }
    findLayer.frame = contentFrame
    findLayer.subviews = []
    guard !foundRanges.isEmpty else { return }
    let manager = textLayoutManager
    let content = textContentManager
    let viewport = manager.textViewportLayoutController.viewportRange ?? manager.documentRange
    let first = content.offset(from: content.documentRange.location, to: viewport.location)
    let last = content.offset(from: content.documentRange.location, to: viewport.endLocation)
    // The first match ending in view: matches are in order.
    var low = 0
    var high = foundRanges.count
    while low < high {
      let mid = (low + high) / 2
      if NSMaxRange(foundRanges[mid]) < first { low = mid + 1 } else { high = mid }
    }
    var index = low
    while index < foundRanges.count, foundRanges[index].location <= last {
      let range = foundRanges[index]
      index += 1
      guard let textRange = NSTextRange(range, in: content) else { continue }
      let color = range == currentFound ? Self.currentFindColor : Self.findColor
      manager.enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) {
        _, frame, _, _ in
        self.findLayer.addSubview(EditorTintView(frame: frame.insetBy(dx: -1, dy: 0).integral, color: color))
        return true
      }
    }
  }

  /// The whole text.
  var plainText: String { text ?? "" }

  /// Edit's Make Upper Case and Make Lower Case (v1.92.2, the human): changes the selection, or the word at the
  /// cursor when nothing is selected, as one undoable edit that reaches the document (and
  /// so saves) like typing, leaving the changed text selected. STTextView's own
  /// `uppercaseWord(_:)` and its kin act on the word around the cursor, not the selection,
  /// and validate as enabled even where nothing can be typed.
  @discardableResult
  func transformSelection(named name: String, _ change: (String) -> String) -> Bool {
    guard isEditable else { return false }
    var range = textSelection
    if range.length == 0 {
      selectWord(nil)
      range = textSelection
    }
    guard range.length > 0, NSMaxRange(range) <= (plainText as NSString).length else {
      return false
    }
    let old = (plainText as NSString).substring(with: range)
    let new = change(old)
    guard new != old else { return true }
    undoManager?.beginUndoGrouping()
    replaceCharacters(in: range, with: new)
    undoManager?.setActionName(name)
    undoManager?.endUndoGrouping()
    textSelection = NSRange(location: range.location, length: (new as NSString).length)
    return true
  }

  // MARK: - The muscle memory of text (v1.94.0; the edits are `EditorTextEdits`)

  /// Makes one key's edit: one replacement, one undo step (named, if `name` is given),
  /// reaching the document like typing, then the edit's selection.
  func apply(_ edit: EditorTextEdits.Edit, named name: String? = nil) {
    guard isEditable else { return }
    breakUndoCoalescing()
    undoManager?.beginUndoGrouping()
    replaceCharacters(in: edit.range, with: edit.text)
    if let name { undoManager?.setActionName(name) }
    undoManager?.endUndoGrouping()
    breakUndoCoalescing()
    textSelection = edit.selection
    scrollRangeToVisible(edit.selection)
  }

  private var nsText: NSString { plainText as NSString }

  /// Tab: indents a selection's lines, never replacing it; with nothing selected, spaces
  /// to the next 4-column stop. (STTextView's own replaces the selection with a tab.)
  package override func insertTab(_ sender: Any?) {
    let selection = textSelection
    apply(
      selection.length > 0
        ? EditorTextEdits.indent(nsText, selection) : EditorTextEdits.tab(nsText, at: selection.location),
      named: selection.length > 0 ? "Indent" : nil)
  }

  /// ⇧Tab: outdents the lines a selection touches, or the caret's line.
  package override func insertBacktab(_ sender: Any?) { outdentLines() }

  /// ⌘] (Edit › Indent): every line a selection touches, or the caret's line.
  func indentLines() { apply(EditorTextEdits.indent(nsText, textSelection), named: "Indent") }

  /// ⌘[ (Edit › Outdent).
  func outdentLines() { apply(EditorTextEdits.outdent(nsText, textSelection), named: "Outdent") }

  /// Return keeps the line's indent, trimming a line left holding only that.
  package override func insertNewline(_ sender: Any?) {
    apply(EditorTextEdits.newline(nsText, textSelection))
  }

  /// Smart ⌘←: the first non-blank character, then column 0 (a line is one row).
  package override func moveToLeftEndOfLine(_ sender: Any?) { smartLineStart(extending: false) }
  package override func moveToBeginningOfLine(_ sender: Any?) { smartLineStart(extending: false) }
  package override func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) {
    smartLineStart(extending: true)
  }
  package override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) {
    smartLineStart(extending: true)
  }

  private func smartLineStart(extending: Bool) {
    let before = textSelection
    let caret = before.location
    let target = EditorTextEdits.lineStart(nsText, from: caret)
    if extending {
      let anchor = NSMaxRange(before)
      textSelection = NSRange(location: min(target, anchor), length: abs(anchor - target))
    } else {
      textSelection = NSRange(location: target, length: 0)
    }
  }

  /// What marks a whole line on the pasteboard, so pasting it goes above the caret's line.
  static let wholeLineType = NSPasteboard.PasteboardType("au.fjcp.fx-macroscope.whole-line")

  /// The pasteboard cut, copy and paste use (a private one in tests).
  var pasteboard = NSPasteboard.general

  /// ⌘C: with nothing selected, the whole line.
  package override func copy(_ sender: Any?) {
    guard textSelection.length == 0 else {
      let range = textSelection
      guard range.length > 0 else { return }
      pasteboard.clearContents()
      pasteboard.setString(nsText.substring(with: range), forType: .string)
      return
    }
    let line = EditorTextEdits.wholeLine(nsText, at: textSelection.location)
    let board = pasteboard
    board.clearContents()
    board.setString(line.text, forType: .string)
    board.setString(line.text, forType: Self.wholeLineType)
  }

  /// ⌘X: with nothing selected, the whole line.
  package override func cut(_ sender: Any?) {
    guard isEditable else { return }
    let selection = textSelection
    copy(sender)
    let range =
      selection.length > 0
      ? selection : EditorTextEdits.wholeLine(nsText, at: selection.location).range
    apply(.init(range: range, text: "", selection: NSRange(location: range.location, length: 0)),
      named: "Cut")
  }

  /// ⌘V: a whole line copied here goes above the caret's line when nothing is selected.
  package override func paste(_ sender: Any?) {
    let board = pasteboard
    guard isEditable, let string = board.string(forType: .string) else { return }
    let selection = textSelection
    if selection.length == 0, board.string(forType: Self.wholeLineType) == string {
      apply(EditorTextEdits.pasteLineAbove(nsText, line: string, at: selection.location),
        named: "Paste")
    } else {
      // A text file takes text: never another app's fonts and colours.
      let end = selection.location + (string as NSString).length
      apply(.init(range: selection, text: string, selection: NSRange(location: end, length: 0)),
        named: "Paste")
    }
  }

  /// The height STTextView last sized the view to: its text's.
  private var textHeight: CGFloat = 0

  /// STTextView sizes the view to its text, so a short file's view stopped short of the
  /// pane's foot (v1.92.2, the human): below it showed the window, and a click there missed
  /// the text. The view is kept at least as tall as the clip view, so it fills the pane and
  /// a click below the last line puts the cursor at the end.
  package override func setFrameSize(_ newSize: NSSize) {
    textHeight = newSize.height
    setFilledSize(width: newSize.width)
  }

  /// Sizes the view to its text or the clip view, whichever is taller (after a resize);
  /// wrapping, as wide as the clip view, too.
  func fillClipView() {
    setFilledSize(width: wraps ? clipWidth ?? frame.width : frame.width)
  }

  /// Whether long lines wrap at the view's width (View › Wrap Lines, 23 Nov).
  package var wraps: Bool { !isHorizontallyResizable }

  /// The clip view's width.
  private var clipWidth: CGFloat? { enclosingScrollView?.contentView.bounds.width }

  /// Wraps long lines at the view's width, or lets them run on (the default, with the
  /// text scrolling sideways). STTextView keeps the view's width when it stops growing
  /// with its text, so wrapping narrows it to the clip view and scrolls back to the left.
  package func setWraps(_ wraps: Bool) {
    guard wraps != self.wraps else { return }
    isHorizontallyResizable = !wraps
    enclosingScrollView?.hasHorizontalScroller = !wraps
    if wraps, let scroll = enclosingScrollView {
      fillClipView()
      let origin = scroll.contentView.bounds.origin
      scroll.contentView.scroll(to: NSPoint(x: 0, y: origin.y))
      scroll.reflectScrolledClipView(scroll.contentView)
    }
    needsLayout = true
  }

  private func setFilledSize(width: CGFloat) {
    let clip = enclosingScrollView?.contentView.bounds.height ?? 0
    let size = NSSize(width: width, height: max(textHeight, clip))
    guard size != frame.size else { return }
    super.setFrameSize(size)
  }

  /// Takes typing, or not; the current line is marked only while it does.
  func setEditable(_ editable: Bool) {
    isEditable = editable
    if !editable { isSelectable = true }
    highlightSelectedLine = editable
  }

  package override func layout() {
    super.layout()
    layoutTints()
    layoutFound()
    layoutVisuals()
    refreshIBeam()
  }

  // MARK: - The visualisation (v1.97.0; the scanning is `EditorVisuals`)

  /// The text's line endings, counted at its last change.
  private(set) var endings = EditorEndings()
  /// Draws the tabs' arrows, the odd line endings and the invisible characters in view.
  private let visualsView = EditorVisualsView()
  private var toolTipTags: [NSView.ToolTipTag] = []

  private var textStorage: NSTextStorage? {
    (textContentManager as? NSTextContentStorage)?.textStorage
  }

  /// After a change to the text: counts the line endings again.
  func refreshVisuals() {
    guard let storage = textStorage else { return }
    endings = EditorVisuals.endings(storage.string as NSString)
    needsLayout = true
  }

  /// The marks for the text in the laid-out viewport (whole lines), never the rest.
  private func layoutVisuals() {
    if visualsView.superview !== self {
      addSubview(visualsView, positioned: .above, relativeTo: nil)
    }
    visualsView.frame = contentFrame
    for tag in toolTipTags { removeToolTip(tag) }
    toolTipTags = []
    var items: [EditorVisualsView.Item] = []
    defer { if visualsView.items != items { visualsView.items = items } }
    let manager = textLayoutManager
    let content = textContentManager
    guard let storage = textStorage, storage.length > 0,
      let viewport = manager.textViewportLayoutController.viewportRange
    else { return }
    let text = storage.string as NSString
    let first = min(content.offset(from: content.documentRange.location, to: viewport.location), text.length)
    let last = min(content.offset(from: content.documentRange.location, to: viewport.endLocation), text.length)
    let span = text.paragraphRange(for: NSRange(location: first, length: max(0, last - first)))
    let origin = contentFrame.origin
    func frame(_ range: NSRange) -> CGRect? {
      guard let textRange = NSTextRange(range, in: content) else { return nil }
      return manager.textSegmentFrame(in: textRange, type: .standard)
    }
    func tip(_ rect: CGRect, _ help: String) {
      toolTipTags.append(
        addToolTip(rect.offsetBy(dx: origin.x, dy: origin.y), owner: help as NSString, userData: nil))
    }
    for mark in EditorVisuals.marks(text, in: span, endings: endings.marked) {
      switch mark {
      case .tab(let range):
        if let rect = frame(range) { items.append(.tab(rect)) }
      case .ending(let range, let ending):
        guard let location = content.location(content.documentRange.location, offsetBy: range.location),
          let caret = manager.textSegmentFrame(at: location, type: .standard)
        else { continue }
        let rect = EditorVisualsView.endingRect(ending.rawValue, at: caret)
        items.append(.ending(ending.rawValue, rect))
        tip(rect, "This line ends in \(ending.rawValue); most of the file's lines end in \(endings.commonest.rawValue)")
      case .invisible(let range, let invisible):
        guard let rect = frame(range) else { continue }
        let bar = CGRect(x: rect.minX - 1, y: rect.minY, width: max(rect.width, 2), height: rect.height)
        items.append(.invisible(bar))
        tip(bar.insetBy(dx: -3, dy: 0), invisible.help)
      }
    }
  }

  /// The visualisation's marks in view, for tests.
  var visualItemsForTests: [EditorVisualsView.Item] { visualsView.items }

  /// One view per tinted line, across the whole width; an empty span (text only on the
  /// other side) is a bar where it would go.
  private func layoutTints() {
    if tintLayer.superview !== self {
      addSubview(tintLayer, positioned: .below, relativeTo: nil)
    }
    tintLayer.frame = contentFrame
    tintLayer.subviews = []
    guard !tints.isEmpty else { return }
    let manager = textLayoutManager
    let content = textContentManager
    let width = tintLayer.bounds.width
    func add(_ rect: CGRect, _ color: NSColor) {
      tintLayer.addSubview(EditorTintView(frame: rect.integral, color: color))
    }
    let text = plainText as NSString
    for tint in tints {
      // A span's final line break belongs to its last line, not to the (empty) line
      // after it; a blank line's lone break is that line.
      var span = tint.range
      let endsInBreak =
        span.length > 0 && NSMaxRange(span) <= text.length
        && text.character(at: NSMaxRange(span) - 1) == 10
      if endsInBreak { span.length -= 1 }
      guard let range = NSTextRange(span, in: content) else { continue }
      manager.ensureLayout(for: range)
      if range.isEmpty, endsInBreak {
        guard let caret = manager.textSegmentFrame(at: range.location, type: .standard) else {
          continue
        }
        add(CGRect(x: 0, y: caret.minY, width: width, height: caret.height), tint.color)
        continue
      }
      if range.isEmpty {
        // Where the text would go (downstream: at a line's start, that line, not the end
        // of the one before); at the very end there's no caret position, so just below
        // the last line.
        var y = manager.textSegmentFrame(at: range.location, type: .standard, options: [])?.minY
        if y == nil, span.location > 0,
          let last = NSTextRange(NSRange(location: span.location - 1, length: 1), in: content)
        {
          manager.ensureLayout(for: last)
          y = manager.textSegmentFrame(in: last, type: .standard)?.maxY
        }
        guard let y else { continue }
        add(CGRect(x: 0, y: y, width: width, height: 3), tint.color)
        continue
      }
      var lines: [CGRect] = []
      manager.enumerateTextSegments(in: range, type: .standard, options: [.rangeNotRequired]) {
        _, frame, _, _ in
        let line = CGRect(x: 0, y: frame.minY, width: width, height: frame.height)
        if let last = lines.last, abs(last.minY - line.minY) < 0.5 {
          lines[lines.count - 1] = last.union(line)
        } else {
          lines.append(line)
        }
        return true
      }
      for line in lines { add(line, tint.color) }
    }
  }
}

/// Draws the visualisation's marks over the text (v1.97.0): a faint arrow across each
/// tab, a tag after each odd line ending, a bar where an invisible character sits. Clicks
/// go through to the text.
final class EditorVisualsView: NSView {
  enum Item: Equatable {
    case tab(CGRect)
    case ending(String, CGRect)
    case invisible(CGRect)
  }

  var items: [Item] = [] {
    didSet { needsDisplay = true }
  }

  static let tabColor = NSColor.tertiaryLabelColor
  static let endingColor = NSColor.systemOrange
  static let invisibleColor = NSColor.systemRed
  private static let endingFont = NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold)

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// Where an ending's tag goes: just after the line's last character.
  static func endingRect(_ label: String, at caret: CGRect) -> CGRect {
    let size = (label as NSString).size(withAttributes: [.font: endingFont])
    let height = min(size.height + 2, max(caret.height - 2, 8))
    return CGRect(
      x: caret.minX + 4, y: caret.midY - height / 2, width: size.width + 6, height: height)
  }

  override func draw(_ dirtyRect: NSRect) {
    for item in items {
      switch item {
      case .tab(let rect):
        guard rect.width >= 8, rect.intersects(dirtyRect) else { continue }
        let y = rect.midY.rounded() + 0.5
        let start = rect.minX + 2
        let end = rect.maxX - 3
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: start, y: y))
        arrow.line(to: NSPoint(x: end, y: y))
        arrow.move(to: NSPoint(x: end - 3, y: y - 3))
        arrow.line(to: NSPoint(x: end, y: y))
        arrow.line(to: NSPoint(x: end - 3, y: y + 3))
        arrow.lineWidth = 1
        Self.tabColor.setStroke()
        arrow.stroke()
      case .ending(let label, let rect):
        guard rect.intersects(dirtyRect) else { continue }
        let box = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        Self.endingColor.withAlphaComponent(0.15).setFill()
        box.fill()
        Self.endingColor.withAlphaComponent(0.8).setStroke()
        box.lineWidth = 1
        box.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
          .font: Self.endingFont, .foregroundColor: Self.endingColor,
        ]
        let size = (label as NSString).size(withAttributes: attributes)
        (label as NSString).draw(
          at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
          withAttributes: attributes)
      case .invisible(let rect):
        guard rect.intersects(dirtyRect.insetBy(dx: -4, dy: 0)) else { continue }
        Self.invisibleColor.withAlphaComponent(0.85).setFill()
        NSRect(x: rect.minX, y: rect.minY + 1, width: rect.width, height: rect.height - 2).fill()
        // A cap, so a bar between two characters still catches the eye.
        let cap = NSBezierPath()
        cap.move(to: NSPoint(x: rect.midX - 3, y: rect.minY))
        cap.line(to: NSPoint(x: rect.midX + 3, y: rect.minY))
        cap.line(to: NSPoint(x: rect.midX, y: rect.minY + 4))
        cap.close()
        cap.fill()
      }
    }
  }
}

/// Holds the tinted lines, in the text's (flipped) coordinates.
private final class EditorTintLayer: NSView {
  override var isFlipped: Bool { true }
}

/// One tinted line: it draws its colour itself (a layer's background colour would be
/// left out of a PDF or a cached display, and so out of the screenshots).
private final class EditorTintView: NSView {
  let color: NSColor

  init(frame: NSRect, color: NSColor) {
    self.color = color
    super.init(frame: frame)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    // The dirty rect may reach beyond the bounds since macOS 14 (item 215417).
    bounds.intersection(dirtyRect).fill()
  }
}

/// A span of text drawn on a colour.
package struct EditorTint {
  package var range: NSRange
  package var color: NSColor

  package init(range: NSRange, color: NSColor) {
    self.range = range
    self.color = color
  }
}
