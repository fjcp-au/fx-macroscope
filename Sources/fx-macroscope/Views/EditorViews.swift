import AppKit
import EditorCore
import MacsSharedCore
import MicroProtocol
import SwiftUI
import MacsEditor

/// The SwiftUI wrapper where SwiftUI still lays an editor out (a row's file pane, until
/// macs-7, and the screenshots): the AppKit `EditorPaneNSView`.
struct EditorPaneView: NSViewRepresentable {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let viewer: ViewerSession
  let editor: EditorDocument
  let isSelected: Bool
  /// Find and the focus (passed in only by the screenshots); else the pane's own.
  var controller: EditorTextController? = nil

  func makeNSView(context: Context) -> EditorPaneNSView {
    EditorPaneNSView(
      model: model, viewer: viewer, editor: editor,
      controller: controller ?? EditorTextController(), window: window)
  }

  func updateNSView(_ view: EditorPaneNSView, context: Context) {
    view.show(
      isSelected: isSelected, inTab: context.environment.columnInTab,
      chrome: context.environment.columnChrome)
  }

  static func dismantleNSView(_ view: EditorPaneNSView, coordinator: ()) {
    view.tearDown()
  }
}

/// An editor in the detail column (fx-agents-arch's `editor-sessions-design.md`; AppKit
/// since macs-5, item 113359): the file's name over its text, with few visible controls
/// (the conversational-UI direction): ⌘S saves now (it saves itself a second after the
/// last edit anyway), ⌘F finds and ⌥⌘F replaces in a bar of our own (`EditorFindBarView`),
/// ⌘Z undoes. A reader's view is read only, with Take Over; a merge waiting for the writer
/// takes the text's place; what's wrong with the file says so instead. Every open editor
/// stays mounted, as a viewer does, so its cursor, scroll and history survive a change of
/// row; `isSelected` says whether it's the one showing.
@MainActor
final class EditorPaneNSView: NSView {
  private let model: AppModel
  /// The window it shows in, whose selection its actions change.
  private let macroWindow: MacroWindow?
  let viewer: ViewerSession
  let editor: EditorDocument
  let controller: EditorTextController
  private(set) var isSelected = false
  private var inTab = false
  /// The strip column's close and title drag (044915), as its only header.
  private var chrome: ColumnChrome?
  private var isTornDown = false
  /// The place the file was left at, still to restore as its text first shows.
  private var placeRestored = false

  private let header = FileColumnHeaderView(symbol: "square.and.pencil")
  private let endings = PaneChrome.label(middle: false)
  private let position = PaneChrome.label(middle: false)
  private lazy var takeOver = FilePaneButton(
    "Take Over", help: "Edit here; the window editing now gets a read-only view"
  ) { [weak self] in self?.editor.takeOver() }
  private let banner: EditorBannerView
  private let bannerLine = PaneSeparator()
  private let jumpBar: EditorJumpBarView
  private let jumpLine = PaneSeparator()
  private let findBar: EditorFindBarView
  private let findLine = PaneSeparator()
  private let slot = FileContentSlot()
  private let wrapSign: EditorFindWrapSignView

  /// The text while it shows, with its heading path over it; made afresh each time the
  /// text comes back (after a merge, say), as the SwiftUI view was.
  private var text: (host: EditorTextHost, view: NSView, path: HeadingPathBarView)?
  private var merge: EditorMergeView?
  private var notice: FileNoticeView?
  private var busy: FileBusyView?

  init(
    model: AppModel, viewer: ViewerSession, editor: EditorDocument,
    controller: EditorTextController, window: MacroWindow? = nil
  ) {
    self.model = model
    macroWindow = window
    self.viewer = viewer
    self.editor = editor
    self.controller = controller
    banner = EditorBannerView(editor: editor)
    jumpBar = EditorJumpBarView(
      jump: controller.jump, go: { controller.reveal($0) },
      cancel: {
        controller.jump.hide()
        controller.focus()
      })
    findBar = EditorFindBarView(find: controller.find)
    wrapSign = EditorFindWrapSignView(find: controller.find)
    super.init(frame: .zero)
    wantsLayer = true
    paintBackground()
    build()
    // The selection a message's editor context sends (v1.103.0).
    // Moved by a change to the text, it follows (084231).
    controller.selectionChanged = { [weak viewer, weak controller] in
      viewer?.noteSelection($0, from: controller)
    }
    controller.selectionMoved = { [weak viewer, weak controller] in
      guard let controller else { return }
      viewer?.noteSelectionMoved($0, by: controller)
    }
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func build() {
    // Line endings other than LF (v1.97.0); a mixed file's odd ones are tagged on their
    // lines.
    endings.font = .monospacedSystemFont(
      ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    endings.textColor = .systemOrange
    endings.toolTip =
      "This file's line endings aren't all LF; in a mixed file, the lines that differ from most are tagged"
    // Where the caret is (v1.96.0): the line, the column (tabs to 4-column stops), the
    // offset; what's selected.
    position.font = NSFont.preferredFont(forTextStyle: .callout).monospacedDigits
    position.textColor = .secondaryLabelColor
    position.toolTip =
      "Line, column (tabs to 4-column stops) and offset (UTF-16) of the caret · ⌘J goes to a line"
    for view in [endings, position, takeOver] as [NSView] {
      header.actions.addArrangedSubview(view)
    }

    // The content, with find's wrap sign centred over it.
    let content = NSView()
    filePanePin(slot, in: content)
    wrapSign.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(wrapSign)
    NSLayoutConstraint.activate([
      wrapSign.centerXAnchor.constraint(equalTo: content.centerXAnchor),
      wrapSign.centerYAnchor.constraint(equalTo: content.centerYAnchor),
    ])
    let parts: [NSView] = [
      header, PaneSeparator(), banner, bannerLine, jumpBar, jumpLine, findBar, findLine, content,
    ]
    filePanePin(filePaneColumn(parts, fill: content), in: self)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    paintBackground()
  }

  private func paintBackground() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = ColumnsBackground.color.cgColor
    }
  }

  /// What the wrapper says each time SwiftUI updates it.
  func show(isSelected: Bool, inTab: Bool, chrome: ColumnChrome? = nil) {
    self.isSelected = isSelected
    self.inTab = inTab
    self.chrome = chrome
    apply()
  }

  /// The pane is going: the first visible line, for the next time the file opens
  /// (`ViewerPlaces`); then stop observing and let the document go.
  func tearDown() {
    guard !isTornDown else { return }
    if showsText, let offset = controller.topLineOffset() {
      ViewerPlaces.editors.set(offset, for: placeKey)
    }
    isTornDown = true
    dropText()
    merge?.tearDown()
    banner.tearDown()
    jumpBar.tearDown()
    findBar.tearDown()
    wrapSign.tearDown()
  }

  /// The file's key among the places remembered: its microspace and its path.
  private var placeKey: PlaceKey {
    ViewerPlaces.key(microspace: viewer.microspaceID, path: viewer.path)
  }

  /// Whether the text shows (not a merge, not a notice).
  private var showsText: Bool { editor.hasText && (editor.merge == nil || !editor.isWriter) }

  private func apply() {
    guard !isTornDown else { return }
    let showsText = self.showsText
    applyHeader(showsText: showsText)
    let bannerShown = banner.update()
    bannerLine.isHidden = !bannerShown
    let jumpShown = controller.jump.isShown && showsText
    if jumpShown, jumpBar.isHidden { jumpBar.focus() }
    jumpBar.isHidden = !jumpShown
    jumpLine.isHidden = !jumpShown
    let findShown = controller.find.isShown && showsText
    findBar.isHidden = !findShown
    findLine.isHidden = !findShown
    applyContent()
    // What the SwiftUI view did on appearing and on each change: each is guarded, so
    // doing them on every change is the same.
    _ = viewer.placeRequest
    _ = viewer.wantsTextFocus
    revealRequestedPlace()
    restoreRememberedPlace()
    takeRequestedFocus()
  }

  /// Its column's header (design 5): the pencil, the name and the editor's state, then the
  /// line endings, the caret's place and Take Over.
  private func applyHeader(showsText: Bool) {
    header.show(title: viewer.name, help: viewer.path, detail: EditorPresentation.status(editor))
    header.place(inTab: inTab, popOut: nil, close: nil, chrome: chrome)
    let lineEndings = showsText ? controller.caret.lineEndings : nil
    endings.stringValue = lineEndings ?? ""
    endings.isHidden = lineEndings == nil
    let place = showsText ? controller.caret.position?.text : nil
    position.stringValue = place ?? ""
    position.isHidden = place == nil
    takeOver.isHidden = editor.role != .reader
  }

  private func applyContent() {
    if editor.isWriter, let pending = editor.merge {
      dropText()
      if merge == nil {
        merge = EditorMergeView(editor: editor, merge: pending, state: viewer.mergeChoices)
      }
      merge?.show(merge: pending)
      if let merge { slot.show(merge) }
      return
    }
    merge?.tearDown()
    merge = nil
    if editor.hasText {
      showText()
    } else if let failure = editor.failure {
      dropText()
      showNotice(
        .init(title: "Can't edit this file", symbol: "exclamationmark.triangle", text: failure))
    } else if let state = editor.state, state != .ok, state != .merging {
      dropText()
      let words = EditorPresentation.notice(state, detail: editor.detail)
      let offersViewer = state.offersViewer && model.offersViewers
      showNotice(
        .init(
          title: words.title, symbol: words.symbol, text: words.text,
          rule: state == .refused || state == .readOnly ? editor.detail.rule : nil,
          action: offersViewer ? "Open in a Viewer" : nil))
    } else {
      dropText()
      let words = editor.state == nil ? "Opening…" : "Loading…"
      if busy?.text != words { busy = FileBusyView(words, live: isSelected) }
      busy?.setLive(isSelected)
      if let busy { slot.show(busy) }
    }
  }

  private func showText() {
    if text == nil {
      let host = EditorTextHost(
        document: editor, controller: controller, editable: editor.canEdit,
        peers: viewer.editorPeers, wraps: viewer.wrapsLines)
      // A Markdown file's heading path (macs-7): shown once the text scrolls.
      let path = HeadingPathBarView(model: controller.headingPath) { [controller] in
        controller.goToHeading($0)
      }
      let view = NSView()
      filePanePin(host.scrollView, in: view)
      path.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(path)
      NSLayoutConstraint.activate([
        path.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        path.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        path.topAnchor.constraint(equalTo: view.topAnchor),
        path.heightAnchor.constraint(equalToConstant: HeadingPath.barHeight),
      ])
      text = (host, view, path)
    }
    guard let text else { return }
    text.host.update(editable: editor.canEdit, wraps: viewer.wrapsLines)
    slot.show(text.view)
  }

  private func dropText() {
    guard let text else { return }
    text.host.detach()
    text.path.tearDown()
    self.text = nil
  }

  private func showNotice(_ content: FileNoticeView.Content) {
    if notice?.content != content {
      notice = FileNoticeView(content) { [weak self] in
        guard let self else { return }
        model.within(macroWindow) { model.viewEditor(viewer.id) }
      }
    }
    if let notice { slot.show(notice) }
  }

  /// Opening, the text goes back to the line it was left at, once; a requested place (a
  /// link's line, ⌘J) wins. On the next turn, after the text's first layout.
  private func restoreRememberedPlace() {
    guard !placeRestored, showsText else { return }
    placeRestored = true
    guard viewer.placeRequest == nil, let offset = ViewerPlaces.editors.place(for: placeKey)
    else { return }
    DispatchQueue.main.async { [controller] in _ = controller.scrollToLine(at: offset) }
  }

  /// A new scratch note's text takes the keyboard (macs-6), once it shows in the selected
  /// pane; a turn later too, as the text view (and a composer selecting the row focuses)
  /// may come after.
  private func takeRequestedFocus() {
    guard viewer.wantsTextFocus, isSelected, showsText else { return }
    if controller.focus() { viewer.wantsTextFocus = false }
    DispatchQueue.main.async { [viewer, controller] in
      // Once, whatever the result: a request left standing would take the keyboard the next
      // time this pane is selected (review N3).
      guard viewer.wantsTextFocus else { return }
      _ = controller.focus()
      viewer.wantsTextFocus = false
    }
  }

  /// A link's line, once the text shows to take it (the text view may come a turn later).
  private func revealRequestedPlace() {
    guard let request = viewer.placeRequest, showsText else { return }
    if controller.reveal(request.place) {
      viewer.placeRequest = nil
    } else {
      DispatchQueue.main.async { [viewer, controller] in
        if viewer.placeRequest == request, controller.reveal(request.place) {
          viewer.placeRequest = nil
        }
      }
    }
  }

  /// The editor's keys, while it's the one showing: ⌘S, find's, ⌘J.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isSelected, !isTornDown else { return super.performKeyEquivalent(with: event) }
    if editor.isWriter, EditorKeyEquivalent.matches(event, key: "s", modifiers: .command) {
      editor.save()
      return true
    }
    if editor.hasText, let key = EditorFindKey.key(for: event) {
      key.perform(controller.find)
      return true
    }
    if showsText, EditorKeyEquivalent.matches(event, key: EditorJump.key, modifiers: .command) {
      controller.jump.show()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// The strip over the text (`EditorBanner`): its symbol, its words and a read-only file's
/// rule, and Save Again when a save failed or the file has gone. Hidden while there is
/// none.
@MainActor
private final class EditorBannerView: NSView {
  private let editor: EditorDocument
  private let symbol = NSImageView()
  private let words = NSTextField(wrappingLabelWithString: "")
  private let rule = NSTextField(wrappingLabelWithString: "")
  private lazy var saveAgain = FilePaneButton("Save Again", small: false) { [weak self] in
    self?.editor.save()
  }
  private var isTornDown = false

  init(editor: EditorDocument) {
    self.editor = editor
    super.init(frame: .zero)
    wantsLayer = true
    symbol.contentTintColor = .secondaryLabelColor
    symbol.setContentHuggingPriority(.required, for: .horizontal)
    let callout = NSFont.preferredFont(forTextStyle: .callout)
    words.font = callout
    words.isSelectable = false
    rule.font = .monospacedSystemFont(ofSize: callout.pointSize, weight: .regular)
    rule.textColor = .secondaryLabelColor
    rule.isSelectable = true
    let lines = NSStackView(views: [words, rule])
    lines.orientation = .vertical
    lines.alignment = .leading
    lines.spacing = 2
    lines.setContentCompressionResistancePriority(.init(250), for: .horizontal)
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let row = NSStackView(views: [symbol, lines, spacer, saveAgain])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
    filePanePin(row, in: self)
    isHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    paint()
  }

  private func paint() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }
  }

  func tearDown() { isTornDown = true }

  /// Shows the editor's banner, if any; says whether one shows. The pane calls it from its
  /// own observing, so what it reads redraws the pane.
  func update() -> Bool {
    guard !isTornDown, let banner = EditorBanner(editor) else {
      isHidden = true
      return false
    }
    paint()
    symbol.image = NSImage(systemSymbolName: banner.symbol, accessibilityDescription: nil)
    words.stringValue = banner.text
    rule.stringValue = banner.rule ?? ""
    rule.isHidden = banner.rule == nil
    // A reader's Take Over is the header's, in every state; not here again.
    saveAgain.isHidden = !(banner.offersSave && editor.isWriter)
    isHidden = false
    return true
  }
}

/// The merge view: the file changed on disk while the writer's edits waited. Side by
/// side (yours, the disk's), each difference tinted, a choice per difference (yours
/// unless changed), then Done; or every difference from one side. The text is read only
/// meanwhile: the process takes no edits while it merges. The choices and the difference
/// in hand are the editor's (`EditorMergeChoices`), so two windows showing the merge
/// agree (v1.98.0). AppKit since macs-5: it observes the choices and redraws itself.
@MainActor
final class EditorMergeView: NSView {
  private let editor: EditorDocument
  private var merge: EditorMerge
  private let state: EditorMergeChoices
  private var isTornDown = false

  private let yours: EditorMergeSideView
  private let disk: EditorMergeSideView
  private let yoursTitle = EditorMergeView.sideTitle()
  private let diskTitle = EditorMergeView.sideTitle()
  private let counter = NSTextField(labelWithString: "")
  private let unchanged = NSTextField(labelWithString: "The file changed on disk.")
  private lazy var previous = FilePaneButton(symbol: "chevron.up", help: "The previous difference") {
    [weak self] in self?.step(by: -1)
  }
  private lazy var next = FilePaneButton(symbol: "chevron.down", help: "The next difference") {
    [weak self] in self?.step(by: 1)
  }
  private lazy var keep: NSSegmentedControl = {
    let control = NSSegmentedControl(
      labels: ["Mine", "Disk's"], trackingMode: .selectOne, target: self,
      action: #selector(keepChanged))
    control.controlSize = .small
    control.setAccessibilityLabel("Keep")
    control.setContentHuggingPriority(.required, for: .horizontal)
    return control
  }()

  init(editor: EditorDocument, merge: EditorMerge, state: EditorMergeChoices) {
    self.editor = editor
    self.merge = merge
    self.state = state
    yours = EditorMergeSideView(path: editor.path)
    disk = EditorMergeSideView(path: editor.path)
    super.init(frame: .zero)
    build()
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// A chosen side's span is green, the other's red; the difference in hand stronger.
  static func tint(chosen: Bool, current: Bool) -> NSColor {
    (chosen ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(
      current ? 0.28 : 0.12)
  }

  private static func sideTitle() -> NSTextField {
    let label = NSTextField(labelWithString: "")
    let callout = NSFont.preferredFont(forTextStyle: .callout)
    label.font = .systemFont(ofSize: callout.pointSize, weight: .medium)
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byTruncatingTail
    return label
  }

  func show(merge: EditorMerge) {
    guard merge != self.merge else { return }
    self.merge = merge
    apply()
  }

  func tearDown() { isTornDown = true }

  private func build() {
    func column(_ title: NSTextField, _ side: EditorMergeSideView) -> NSView {
      let head = NSView()
      title.translatesAutoresizingMaskIntoConstraints = false
      head.addSubview(title)
      NSLayoutConstraint.activate([
        title.leadingAnchor.constraint(equalTo: head.leadingAnchor, constant: 10),
        title.trailingAnchor.constraint(lessThanOrEqualTo: head.trailingAnchor, constant: -10),
        title.topAnchor.constraint(equalTo: head.topAnchor, constant: 4),
        title.bottomAnchor.constraint(equalTo: head.bottomAnchor, constant: -4),
      ])
      return filePaneColumn([head, side.scrollView], fill: side.scrollView)
    }
    let mine = column(yoursTitle, yours)
    let theirs = column(diskTitle, disk)
    let divider = PaneSeparator()
    divider.setContentHuggingPriority(.required, for: .horizontal)
    divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
    let sides = NSStackView(views: [mine, divider, theirs])
    sides.orientation = .horizontal
    sides.distribution = .fill
    sides.spacing = 0
    sides.alignment = .height
    mine.widthAnchor.constraint(equalTo: theirs.widthAnchor).isActive = true

    let icon = NSImageView(
      image: NSImage(systemSymbolName: "arrow.triangle.merge", accessibilityDescription: nil)
        ?? NSImage())
    icon.contentTintColor = .secondaryLabelColor
    counter.font = NSFont.preferredFont(forTextStyle: .body).monospacedDigits
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let keepAll = FilePaneButton("Keep All Mine", small: false) { [weak self] in
      self?.setAll(.yours)
    }
    let takeAll = FilePaneButton("Take All from Disk", small: false) { [weak self] in
      self?.setAll(.disk)
    }
    let done = FilePaneButton("Done", help: "Save the text these choices make", small: false) {
      [weak self] in
      guard let self else { return }
      editor.resolve(state.choices(in: merge))
    }
    done.keyEquivalent = "\r"
    let views: [NSView] = [
      icon, previous, counter, next, keep, unchanged, spacer, keepAll, takeAll, done,
    ]
    let bar = NSStackView(views: views)
    bar.orientation = .horizontal
    bar.alignment = .centerY
    bar.spacing = 10
    bar.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
    filePanePin(filePaneColumn([sides, PaneSeparator(), bar], fill: sides), in: self)
  }

  private func apply() {
    guard !isTornDown else { return }
    let choices = state.choices(in: merge)
    let current = state.current(in: merge)
    let choice = { (index: Int) in choices[index] ?? .yours }
    yoursTitle.stringValue = "Yours"
    diskTitle.stringValue =
      "On disk" + (merge.modified.isEmpty ? "" : ", \(EditorPresentation.time(merge.modified))")
    func tints(_ spans: [EditorSpan], side: EditorMerge.Choice) -> [EditorTint] {
      spans.enumerated().map { index, span in
        EditorTint(
          range: span.range,
          color: Self.tint(chosen: choice(index) == side, current: index == current))
      }
    }
    let mine = merge.differences.map(\.yours)
    let theirs = merge.differences.map(\.disk)
    yours.update(
      text: editor.text, tints: tints(mine, side: .yours),
      focus: mine.indices.contains(current) ? mine[current].range : nil)
    disk.update(
      text: merge.disk, tints: tints(theirs, side: .disk),
      focus: theirs.indices.contains(current) ? theirs[current].range : nil)

    let count = merge.differences.count
    for view in [previous, counter, next, keep] as [NSView] { view.isHidden = count == 0 }
    unchanged.isHidden = count > 0
    if count > 0 {
      counter.stringValue = "Difference \(current + 1) of \(count)"
      keep.selectedSegment = choice(current) == .yours ? 0 : 1
    }
  }

  private func step(by offset: Int) {
    let count = merge.differences.count
    guard count > 0 else { return }
    state.setCurrent((state.current(in: merge) + count + offset) % count, in: merge)
  }

  private func setAll(_ choice: EditorMerge.Choice) {
    for index in merge.differences.indices { state.set(choice, at: index, in: merge) }
  }

  @objc private func keepChanged(_ sender: NSSegmentedControl) {
    let choice: EditorMerge.Choice = sender.selectedSegment == 0 ? .yours : .disk
    state.set(choice, at: state.current(in: merge), in: merge)
  }
}
