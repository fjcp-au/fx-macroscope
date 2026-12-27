import AppKit
import FXLog
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI

let viewerLog = FXLog.Logger(category: "viewer-panel")

/// Every 10 minutes, one `info` line per open viewer panel: file, revision, redraws,
/// last reading drawn. A freeze shows as readings taken but not drawn (070947).
@MainActor
final class ViewerPanelSummary {
  static let shared = ViewerPanelSummary()
  private var panels: [(view: WeakBox, line: @MainActor () -> String?)] = []
  private var timer: Timer?
  private final class WeakBox { weak var object: AnyObject?; init(_ o: AnyObject) { object = o } }

  func add(_ view: MarkdownViewerView) {
    register(view) { [weak view] in view?.summaryLine }
  }

  func add(_ view: WebViewerView) {
    register(view) { [weak view] in view?.summaryLine }
  }

  private func register(_ view: AnyObject, line: @escaping @MainActor () -> String?) {
    panels.append((WeakBox(view), line))
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.report() }
    }
  }

  private func report() {
    panels.removeAll { $0.view.object == nil }
    for panel in panels { if let text = panel.line() { viewerLog.info(text) } }
  }
}

/// How a viewer session is named and drawn (fx-agents-arch's viewer sessions design).
enum ViewerPresentation {
  /// A viewer row's icon, by its file's format.
  static func symbol(_ format: ViewerFormat) -> String {
    switch format {
    case .pdf: "doc.richtext"
    case .image: "photo"
    case .svg: "scribble"
    case .html: "globe"
    case .markdown: "doc.plaintext"
    case .other: "doc"
    }
  }

  /// A size in bytes, as Finder words it.
  static func size(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }

  /// What a viewer says in place of the file, for a state that isn't `ok`.
  static func notice(_ state: ViewerState, detail: ViewerDetail) -> (
    title: String, symbol: String, text: String
  ) {
    switch state {
    case .ok:
      return ("Opening…", "doc", "")
    case .missing:
      // The process says which: "No such file" for one never shown, "File removed"
      // after.
      return (
        detail.message ?? "File removed", "questionmark.folder",
        "It shows here when the file is there."
      )
    case .refused:
      return (
        "Not allowed", "hand.raised",
        detail.message ?? "The microspace's rules don't let this file be read."
      )
    case .tooLarge:
      let sizes: String
      if let size = detail.size, let cap = detail.cap {
        sizes = "It is \(self.size(size)); a viewer shows files up to \(self.size(cap))."
      } else {
        sizes = detail.message ?? "It is over the size a viewer shows."
      }
      return ("Too large to show", "arrow.up.left.and.arrow.down.right", sizes)
    case .error:
      return ("Can't show this file", "exclamationmark.triangle", detail.message ?? "")
    }
  }
}

/// The SwiftUI wrapper where SwiftUI still lays a viewer out (a row's file pane and a side
/// column, until macs-7): the AppKit `ViewerPaneNSView`, told where it sits by the
/// environment (`columnInTab`, `inAgentColumn`, `columnChrome`).
struct ViewerPaneView: NSViewRepresentable {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?
  let viewer: ViewerSession
  let isSelected: Bool
  /// A column's close box (`RowColumnView`): set, the pane is the column's, so it offers no
  /// Edit (that is a row's tab) and a close box.
  var onClose: (() -> Void)? = nil
  /// A side slot's pop-out, given by its slot (`WindowPanels.popOut`); else the row's own.
  var onPopOut: (() -> Void)? = nil

  func makeNSView(context: Context) -> ViewerPaneNSView {
    ViewerPaneNSView(model: model, viewer: viewer, window: window)
  }

  func updateNSView(_ view: ViewerPaneNSView, context: Context) {
    view.show(
      viewer: viewer, isSelected: isSelected, onClose: onClose, onPopOut: onPopOut,
      inTab: context.environment.columnInTab,
      inAgentColumn: context.environment.inAgentColumn,
      chrome: context.environment.columnChrome)
  }

  static func dismantleNSView(_ view: ViewerPaneNSView, coordinator: ()) {
    view.tearDown()
  }
}

/// A viewer in the detail column (AppKit since macs-5, item 113359): a header (the file's
/// name, the format's zoom, Open With ▸) over the file, or over what's wrong with
/// it. Every open viewer stays mounted, shown or not, so its zoom, scroll position and
/// page survive a change of row; `isSelected` says whether it is the one showing.
@MainActor
final class ViewerPaneNSView: NSView {
  private let model: AppModel
  /// The window it shows in, whose selection its actions change.
  private let macroWindow: MacroWindow?
  private(set) var viewer: ViewerSession
  private(set) var isSelected = false
  private var onClose: (() -> Void)?
  private var onPopOut: (() -> Void)?
  private var inTab = false
  /// Drawn in an attached agent's column, which offers no Edit (the lead's 115330).
  private var inAgentColumn = false
  /// The strip column's close and title drag (044915), as its only header.
  private var chrome: ColumnChrome?
  private var isTornDown = false
  private let controls = ViewerControls()

  private let header: FileColumnHeaderView
  private let slot = FileContentSlot()
  /// What the format says of the file, among the actions when the column is a tab's (D5).
  private let info = PaneChrome.label(middle: false)
  private lazy var zoom: NSSegmentedControl = {
    let images = Self.zoomButtons.map {
      NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.help) ?? NSImage()
    }
    let control = NSSegmentedControl(
      images: images, trackingMode: .momentary, target: self, action: #selector(zoomPressed))
    control.controlSize = .small
    for (index, button) in Self.zoomButtons.enumerated() {
      control.setToolTip(button.help, forSegment: index)
    }
    control.setContentHuggingPriority(.required, for: .horizontal)
    return control
  }()
  private lazy var edit = FilePaneButton("Edit", help: "Open the file in an editor") {
    [weak self] in
    guard let self else { return }
    model.within(macroWindow) { model.editViewer(viewer.id) }
  }
  private lazy var open: FilePaneButton = FilePaneButton(AppModel.openWithTitle) { [weak self] in
    guard let self else { return }
    popUpOpenWith(under: open)
  }

  /// The format's view while the file is shown, kept across readings of the file.
  private var formatView: (any ViewerFormatView)?
  private var formatShown: ViewerFormat?
  private var notice: FileNoticeView?
  private var busy: FileBusyView?

  /// The zoom group, left to right: its symbol and its help.
  private static let zoomButtons: [(symbol: String, help: String)] = [
    ("minus.magnifyingglass", "Zoom out"),
    ("1.magnifyingglass", "Actual size"),
    ("arrow.up.left.and.arrow.down.right", "Zoom to fit"),
    ("plus.magnifyingglass", "Zoom in"),
  ]

  init(model: AppModel, viewer: ViewerSession, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window
    self.viewer = viewer
    header = FileColumnHeaderView(symbol: ViewerPresentation.symbol(viewer.format))
    super.init(frame: .zero)
    wantsLayer = true
    paintBackground()
    info.textColor = .secondaryLabelColor
    info.font = PaneChrome.font.monospacedDigits
    for view in [info, zoom, edit, open] as [NSView] { header.actions.addArrangedSubview(view) }
    filePanePin(filePaneColumn([header, PaneSeparator(), slot], fill: slot), in: self)
    paneObserve({ [weak self] in self?.isTornDown ?? true }, label: viewer.path) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    paintBackground()
  }

  private func paintBackground() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = ColumnsBackground.color.cgColor
    }
  }

  /// What the wrapper says each time SwiftUI updates it: the viewer, whether it is the one
  /// showing, its slot's close and pop-out, and where its column sits.
  func show(
    viewer: ViewerSession, isSelected: Bool, onClose: (() -> Void)?, onPopOut: (() -> Void)?,
    inTab: Bool, inAgentColumn: Bool = false, chrome: ColumnChrome? = nil
  ) {
    if viewer !== self.viewer {
      // Another file is another pane: its zoom and controls start afresh.
      dropFormatView()
      controls.clear()
      self.viewer = viewer
    }
    self.isSelected = isSelected
    self.onClose = onClose
    self.onPopOut = onPopOut
    self.inTab = inTab
    self.inAgentColumn = inAgentColumn
    self.chrome = chrome
    apply()
  }

  /// The pane is going: stop observing, and let the format view keep its place.
  func tearDown() {
    isTornDown = true
    dropFormatView()
  }

  private func apply() {
    guard !isTornDown else { return }
    applyContent()
    applyHeader()
  }

  private func applyHeader() {
    header.setSymbol(ViewerPresentation.symbol(viewer.format))
    header.show(title: viewer.name, help: viewer.path, detail: controls.info, digits: true)
    // The strip's close goes to the header alone: `onClose` set means a slot's viewer,
    // which offers no Edit.
    header.place(inTab: inTab, popOut: popOutAction, close: onClose, chrome: chrome)
    info.stringValue = controls.info ?? ""
    info.isHidden = !inTab || controls.info == nil
    zoom.isHidden = controls.zoomIn == nil
    // A text file opens in an editor from here (editor sessions).
    edit.isHidden = !(onClose == nil && !inAgentColumn && model.offersEdit(of: viewer))
    open.isEnabled = viewer.fileURL != nil
    open.toolTip = openHelp
  }

  /// The header's pop-out (macs-4 part 3, D5), Open Panel in New Window (102328): the whole
  /// panel of the window it is drawn in, a column's file or a row's viewer alike; the file
  /// stays where it is.
  var popOutAction: (() -> Void)? {
    if let onPopOut { return onPopOut }
    guard onClose != nil || model.viewer(viewer.id) != nil else { return nil }
    return { [model, macroWindow] in
      model.openPanelInNewWindow(from: macroWindow ?? model.macroWindow)
    }
  }

  private var openHelp: String {
    viewer.fileURL == nil
      ? "The file is on another machine" : "Open the file itself in an app of your choice"
  }

  /// Open With ▸ (macs-6): the apps that open the file, then Other…, under `button`: the
  /// header's, or a too-large file's notice's (macs-23).
  private func popUpOpenWith(under button: NSView) {
    guard let url = viewer.fileURL else { return }
    let menu = NSMenu(title: AppModel.openWithTitle)
    for (index, group) in model.openWithGroups(for: [url]).enumerated() {
      if index > 0 { menu.addItem(.separator()) }
      for entry in group {
        menu.addItem(
          MarkdownMenuItem(title: entry.title) { [model, macroWindow] in
            model.within(macroWindow) { model.perform(entry) }
          })
      }
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
  }

  @objc private func zoomPressed(_ sender: NSSegmentedControl) {
    switch sender.selectedSegment {
    case 0: controls.zoomOut?()
    case 1: controls.actualSize?()
    case 2: controls.zoomToFit?()
    case 3: controls.zoomIn?()
    default: break
    }
  }

  private func applyContent() {
    let document = viewer.document
    switch document.state {
    case nil:
      if let failure = document.failure {
        showNotice(.init(title: "Can't show this file", symbol: "exclamationmark.triangle", text: failure))
      } else {
        showBusy("Opening…")
      }
    case .ok:
      if let file = document.file {
        showFormat(file)
      } else {
        showBusy("Loading…")
      }
    case .some(let state):
      let words = ViewerPresentation.notice(state, detail: document.detail)
      let offersOpen = state == .tooLarge
      showNotice(
        .init(
          title: words.title, symbol: words.symbol, text: words.text,
          rule: state == .refused ? document.detail.rule : nil,
          action: offersOpen ? AppModel.openWithTitle : nil,
          actionHelp: offersOpen ? openHelp : nil,
          actionEnabled: viewer.fileURL != nil))
    }
  }

  private func showFormat(_ file: ViewerFile) {
    if formatShown != file.format || formatView == nil {
      dropFormatView()
      formatView = makeFormatView(file.format)
      formatShown = file.format
    }
    guard let formatView else { return }
    slot.show(formatView)
    formatView.update(file: file, isSelected: isSelected)
  }

  private func makeFormatView(_ format: ViewerFormat) -> any ViewerFormatView {
    switch format {
    case .pdf:
      return PDFViewerView(controls: controls)
    case .image:
      return ImageViewerView(controls: controls)
    case .svg, .html:
      return WebViewerView(viewer: viewer, controls: controls) { [model, viewer, macroWindow] link in
        switch link {
        case .web(let url): model.openInDefaultApp(url)
        case .file(let path): model.within(macroWindow) { model.openViewerLink(path, from: viewer) }
        case .anchor, .none: break
        }
      }
    case .markdown:
      return MarkdownViewerView(
        viewer: viewer, controls: controls, model: model, window: macroWindow)
    case .other:
      return QuickLookViewerView(id: viewer.id, controls: controls)
    }
  }

  private func dropFormatView() {
    formatView?.tearDown()
    formatView = nil
    formatShown = nil
  }

  /// A notice in the file's place; the format view goes, and with it its controls.
  private func showNotice(_ content: FileNoticeView.Content) {
    dropFormatView()
    if notice?.content != content {
      // A too-large file's Open With ▸ (macs-23), under the notice's button.
      notice = FileNoticeView(content) { [weak self] in
        guard let self, let button = notice?.actionButton else { return }
        popUpOpenWith(under: button)
      }
    }
    if let notice { slot.show(notice) }
    clearControlsIfSelected()
  }

  private func showBusy(_ text: String) {
    dropFormatView()
    if busy?.text != text { busy = FileBusyView(text, live: isSelected) }
    busy?.setLive(isSelected)
    if let busy { slot.show(busy) }
    clearControlsIfSelected()
  }

  private func clearControlsIfSelected() {
    guard isSelected else { return }
    if controls.info != nil || controls.zoomIn != nil { controls.clear() }
  }
}

/// A Markdown file in the document view (`MarkdownDocumentView`): its pictures asked of
/// the viewer session, its links opened by the model, and their right-click menu the
/// navigation panel's open choices (item 030947). It has no zoom.
@MainActor
final class MarkdownViewerView: FileContentSlot, ViewerFormatView {
  let document: MarkdownDocumentView
  private let viewer: ViewerSession
  private let controls: ViewerControls
  /// The reading last drawn (`ViewerDocument.reading`), not the wire's `seq`: a viewer
  /// restarted at `seq` 1 still draws (070947).
  private var reading: Int?
  private(set) var redraws = 0
  private var isTornDown = false
  private var isSelected = false

  /// `window` is the one its links act in (nil: the model's active one).
  init(
    viewer: ViewerSession, controls: ViewerControls, model: AppModel,
    window: MacroWindow? = nil
  ) {
    self.viewer = viewer
    self.controls = controls
    document = MarkdownDocumentView(
      image: { [weak viewer] path in await viewer?.document.resource(path)?.data },
      open: { [model, viewer, window] link, click in
        model.within(window) { model.openViewerLink(link, from: viewer, click: click) }
      })
    document.hoverContent = { [model, viewer, window] link in
      model.within(window) { model.viewerLinkHover(link, from: viewer) }
    }
    document.awaitLink = { [model, viewer] link in
      await model.awaitWikiLink(link, from: viewer)
    }
    document.isMissing = { [model, viewer, window] link in
      model.within(window) { model.viewerLinkIsMissing(link, from: viewer) }
    }
    document.linkMenu = LinkMenu(
      plan: { [model, viewer, window] url in
        model.within(window) { model.viewerLinkMenuPlan(url, from: viewer) }
      },
      perform: { [model, window] entry in model.within(window) { model.perform(entry) } },
      adopt: { [model, window] file, session in
        model.within(window) { model.adopt(file, into: session) }
      },
      copyText: { AppModel.copyToPasteboard($0) })
    super.init(frame: .zero)
    show(document)
    ViewerPanelSummary.shared.add(self)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func update(file: ViewerFile, isSelected selected: Bool) {
    let current = viewer.revision
    if reading != current {
      reading = current
      redraws += 1
      viewerLog.debug("redraw \(viewer.path) reading \(current) seq \(file.seq)")
      document.show(markdown: String(decoding: file.data, as: UTF8.self), revision: current)
    }
    if selected, !isSelected { controls.clear() }
    isSelected = selected
  }

  var summaryLine: String? {
    guard !isTornDown else { return nil }
    return "panel \(viewer.path): revision \(viewer.revision), last seq \(viewer.document.file?.seq ?? 0), redraws \(redraws), last reading drawn \(reading ?? 0), \(viewer.notLiveSince == nil ? "live" : "not live")"
  }

  func tearDown() {
    isTornDown = true
    document.tearDown()
  }
}

/// An SVG or HTML file in the shared web view (`ViewerWebController`: JavaScript off,
/// content only through the private scheme, everything else blocked). The page and
/// the files it links to are answered from the viewer session.
@MainActor
final class WebViewerView: FileContentSlot, ViewerFormatView {
  private let viewer: ViewerSession
  private let controls: ViewerControls
  let controller: ViewerWebController
  /// The reading last drawn (`ViewerDocument.reading`), not the wire's `seq` (070947).
  private var reading: Int?
  private(set) var redraws = 0
  private var isSelected = false
  private var isTornDown = false
  private var failure: (text: String, view: FileNoticeView)?

  /// Where the compiled content rule list is kept: MACS's cache, not `~/Library`.
  static let rulesDirectory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".cache/fx-macroscope/viewer-rules", isDirectory: true)

  init(
    viewer: ViewerSession, controls: ViewerControls,
    onLink: @escaping @MainActor (ViewerWeb.Link) -> Void
  ) {
    self.viewer = viewer
    self.controls = controls
    try? FileManager.default.createDirectory(
      at: Self.rulesDirectory, withIntermediateDirectories: true)
    controller = ViewerWebController(rulesDirectory: Self.rulesDirectory) {
      [weak viewer, path = viewer.path] url in
      // Read at each load: a panel that opened a new session answers from its document.
      guard let document = viewer?.document else { return nil }
      return await Self.answer(url, from: document, at: path)
    }
    controller.onLink = onLink
    super.init(frame: .zero)
    paneObserve({ [weak self] in self?.isTornDown ?? true }, label: viewer.path) { [weak self] in
      self?.applyFailure()
    }
    ViewerPanelSummary.shared.add(self)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func update(file: ViewerFile, isSelected selected: Bool) {
    let current = viewer.revision
    if reading == nil {
      // A new view is a viewer opened: it opens where the file was left.
      redraws += 1
      viewerLog.debug("redraw \(viewer.path) reading \(current) seq \(file.seq)")
      controller.show(
        document: viewer.path, revision: current,
        restoring: ViewerPlaces.memory.place(for: placeKey))
    } else if reading != current {
      redraws += 1
      viewerLog.debug("redraw \(viewer.path) reading \(current) seq \(file.seq)")
      controller.show(document: viewer.path, revision: current)
    }
    reading = current
    if selected, !isSelected { adopt() }
    isSelected = selected
  }

  var summaryLine: String? {
    guard !isTornDown else { return nil }
    return "panel \(viewer.path): revision \(viewer.revision), last seq \(viewer.document.file?.seq ?? 0), redraws \(redraws), last reading drawn \(reading ?? 0), \(viewer.notLiveSince == nil ? "live" : "not live")"
  }

  /// Where the page was left (scroll and zoom), for the next time it opens.
  func tearDown() {
    guard !isTornDown else { return }
    isTornDown = true
    let key = placeKey
    Task { @MainActor [controller] in
      if let place = await controller.currentPlace() { ViewerPlaces.memory.set(place, for: key) }
    }
  }

  private func applyFailure() {
    if let text = controller.failure {
      if failure?.text != text {
        failure = (
          text,
          FileNoticeView(
            .init(title: "Can't show this page", symbol: "exclamationmark.triangle", text: text))
        )
      }
      if let view = failure?.view { show(view) }
    } else {
      show(controller.webView)
    }
  }

  /// The file's key among the places remembered: its microspace and its path.
  private var placeKey: PlaceKey {
    ViewerPlaces.key(microspace: viewer.microspaceID, path: viewer.path)
  }

  /// What a load of `url` by the page of the file at `path` is answered with: the
  /// viewer's reading for the page itself, a file it links to asked of the viewer
  /// session, nothing for anything else.
  static func answer(_ url: URL, from document: ViewerDocument, at path: String) async
    -> ViewerSchemeHandler.Answer?
  {
    switch ViewerWeb.target(of: url, document: path) {
    case .document:
      // Every load of the page, the right-click Reload included, asks the toolbox to read
      // the file again (130245). It is answered now from the reading held; a changed file
      // arrives as a new reading and is redrawn, and an unchanged one is dropped as an echo.
      document.refresh()
      return document.file.map { ($0.data, $0.mediaType) }
    case .resource(let relative):
      return await document.resource(relative).map { ($0.data, $0.mediaType) }
    case nil:
      return nil
    }
  }

  private func adopt() {
    controls.clear()
    controls.zoomIn = { [controller] in controller.setZoom(controller.zoom * 1.25) }
    controls.zoomOut = { [controller] in controller.setZoom(controller.zoom / 1.25) }
    controls.actualSize = { [controller] in controller.setZoom(1) }
    controls.zoomToFit = { [controller] in controller.zoomToFit() }
  }
}
