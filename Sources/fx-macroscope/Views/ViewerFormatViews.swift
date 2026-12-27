import AppKit
import ImageIO
import MacsEditor
import MicroProtocol
import PDFKit
import Quartz
import SwiftUI

// The native viewers of a viewer session's file (fx-agents-arch's viewer sessions
// design), one per format: PDFKit, ImageIO in a zoomable scroll view, and Quick Look
// from a temporary copy. SVG and HTML go to the shared web view, Markdown to the
// shared document view (`ViewerViews.swift`). Each has a controller that owns its
// AppKit view, so a new reading of the file redraws in place: the page, the zoom and
// the scroll position stay. The views are AppKit since macs-5 (item 113359): the pane
// (`ViewerPaneView`) hosts each format's view directly, with no SwiftUI between.

/// A format's view in a viewer pane: shown each reading of the file, and told whether
/// its pane is the one showing, when it fills in the header's controls (`ViewerControls`).
@MainActor
protocol ViewerFormatView: NSView {
  func update(file: ViewerFile, isSelected: Bool)
  /// The pane is going, or shows something else now: stop observing, keep the place.
  func tearDown()
}

/// What a viewer's header shows and does for the format being drawn: the format's
/// view fills it in.
@MainActor
@Observable
final class ViewerControls {
  /// A fact about the file for the header (an image's pixel size, a PDF's page).
  var info: String?
  var zoomIn: (() -> Void)?
  var zoomOut: (() -> Void)?
  var actualSize: (() -> Void)?
  var zoomToFit: (() -> Void)?

  func clear() {
    info = nil
    zoomIn = nil
    zoomOut = nil
    actualSize = nil
    zoomToFit = nil
  }
}

// MARK: - PDF

/// A PDF in PDFKit's view, with its page thumbnails: scroll, zoom, search and the
/// outline. A new reading keeps the page, the place on it and the zoom.
@MainActor
@Observable
final class PDFViewerController {
  @ObservationIgnored let pdfView = PDFView()
  @ObservationIgnored let thumbnails = PDFThumbnailView()
  /// The outline's entries, top down, each with its depth; empty for a PDF with none.
  private(set) var outline: [OutlineEntry] = []
  private(set) var pageCount = 0
  /// How many places the last search found, and which one is showing (from 1).
  private(set) var matchCount = 0
  private(set) var matchIndex = 0
  @ObservationIgnored private var matches: [PDFSelection] = []
  @ObservationIgnored private var searched = ""

  struct OutlineEntry: Identifiable {
    let id: Int
    let label: String
    let depth: Int
    let item: PDFOutline
  }

  init() {
    pdfView.autoScales = true
    pdfView.displayMode = .singlePageContinuous
    pdfView.displaysPageBreaks = true
    thumbnails.pdfView = pdfView
    thumbnails.thumbnailSize = NSSize(width: 84, height: 110)
    thumbnails.backgroundColor = .clear
  }

  /// The page showing, from 0; nil with no document.
  var pageIndex: Int? {
    guard let document = pdfView.document, let page = pdfView.currentPage else { return nil }
    return document.index(for: page)
  }

  /// Shows a reading of the file; false when it isn't a PDF PDFKit can open. One
  /// after the first keeps the page, the place on it and the zoom.
  @discardableResult
  func show(_ data: Data) -> Bool {
    guard let document = PDFDocument(data: data) else { return false }
    let hadDocument = pdfView.document != nil
    let index = pageIndex
    let place = pdfView.currentDestination?.point
    let autoScales = pdfView.autoScales
    let scale = pdfView.scaleFactor
    pdfView.document = document
    pageCount = document.pageCount
    outline = Self.entries(of: document.outlineRoot)
    if hadDocument {
      if !autoScales { pdfView.scaleFactor = scale }
      if let index, let page = document.page(at: min(index, document.pageCount - 1)) {
        let destination =
          place.map { PDFDestination(page: page, at: $0) }
          ?? PDFDestination(page: page, at: NSPoint(x: 0, y: page.bounds(for: .cropBox).maxY))
        pdfView.go(to: destination)
      }
    }
    // The search runs again on the new text, the place in it kept where it can be.
    if !searched.isEmpty {
      let at = matchIndex
      find(searched)
      if at > 1, at <= matchCount { show(match: at) }
    }
    return true
  }

  func go(to entry: OutlineEntry) {
    if let destination = entry.item.destination {
      pdfView.go(to: destination)
    } else if let action = entry.item.action {
      pdfView.perform(action)
    }
  }

  func go(toPage index: Int) {
    guard let page = pdfView.document?.page(at: index) else { return }
    pdfView.go(to: page)
  }

  // MARK: Zoom

  func zoomIn() { pdfView.zoomIn(nil) }
  func zoomOut() { pdfView.zoomOut(nil) }

  func actualSize() {
    pdfView.autoScales = false
    pdfView.scaleFactor = 1
  }

  func zoomToFit() { pdfView.autoScales = true }

  // MARK: Search

  /// Finds `text` (any case) and shows the first place; an empty text clears the search.
  func find(_ text: String) {
    searched = text
    matches =
      text.isEmpty ? [] : pdfView.document?.findString(text, withOptions: [.caseInsensitive]) ?? []
    matchCount = matches.count
    matchIndex = 0
    for match in matches { match.color = .systemYellow }
    pdfView.highlightedSelections = matches.isEmpty ? nil : matches
    if matches.isEmpty {
      pdfView.clearSelection()
    } else {
      show(match: 1)
    }
  }

  /// Moves to the next place found (the previous one with `back`), going round.
  func findNext(back: Bool = false) {
    guard matchCount > 0 else { return }
    let next = matchIndex + (back ? -1 : 1)
    show(match: next < 1 ? matchCount : next > matchCount ? 1 : next)
  }

  private func show(match index: Int) {
    guard matches.indices.contains(index - 1) else { return }
    matchIndex = index
    let match = matches[index - 1]
    pdfView.setCurrentSelection(match, animate: true)
    pdfView.go(to: match)
  }

  private static func entries(of root: PDFOutline?) -> [OutlineEntry] {
    var entries: [OutlineEntry] = []
    func add(_ item: PDFOutline, depth: Int) {
      for index in 0..<item.numberOfChildren {
        guard let child = item.child(at: index) else { continue }
        entries.append(
          OutlineEntry(
            id: entries.count, label: child.label ?? "Untitled", depth: depth, item: child))
        add(child, depth: depth + 1)
      }
    }
    if let root { add(root, depth: 0) }
    return entries
  }
}

/// The PDF viewer: the thumbnails beside the pages, a bar with the outline and search.
@MainActor
final class PDFViewerView: NSView, ViewerFormatView, NSSearchFieldDelegate {
  let controller = PDFViewerController()
  private let controls: ViewerControls
  private var seq: Int?
  private var isSelected = false
  private var isTornDown = false
  /// The query last searched for, so Return moves on through its matches.
  private var searchedQuery = ""
  private var outlineShown: [String] = []
  private let thumbnailsButton = FilePaneButton(
    symbol: "sidebar.left", help: "Hide the page thumbnails")
  private let outlineButton = NSPopUpButton(frame: .zero, pullsDown: true)
  private let matchLabel = PaneChrome.label(middle: false)
  private let previousButton = FilePaneButton(symbol: "chevron.up", help: "Previous match")
  private let nextButton = FilePaneButton(symbol: "chevron.down", help: "Next match")
  let searchField = NSSearchField()
  private let pages: PDFPagesView
  private let slot = FileContentSlot()
  private lazy var unreadable = FileNoticeView(
    .init(title: "Can't show this PDF", symbol: "doc.richtext", text: "PDFKit couldn't read it."))

  init(controls: ViewerControls) {
    self.controls = controls
    pages = PDFPagesView(thumbnails: controller.thumbnails, pdfView: controller.pdfView)
    super.init(frame: .zero)
    build()
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.applyBar() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func build() {
    thumbnailsButton.onPress = { [weak self] in self?.toggleThumbnails() }
    outlineButton.isBordered = false
    outlineButton.toolTip = "Outline"
    outlineButton.setAccessibilityLabel("Outline")
    outlineButton.isHidden = true
    matchLabel.font = PaneChrome.captionFont.monospacedDigits
    matchLabel.textColor = .secondaryLabelColor
    previousButton.onPress = { [weak self] in self?.controller.findNext(back: true) }
    nextButton.onPress = { [weak self] in self?.controller.findNext() }
    searchField.placeholderString = "Search"
    searchField.controlSize = .regular
    searchField.sendsWholeSearchString = true
    searchField.delegate = self
    searchField.target = self
    searchField.action = #selector(submitSearch)
    searchField.widthAnchor.constraint(equalToConstant: 180).isActive = true
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let bar = NSStackView(views: [
      thumbnailsButton, outlineButton, spacer, matchLabel, previousButton, nextButton,
      searchField,
    ])
    bar.orientation = .horizontal
    bar.alignment = .centerY
    bar.spacing = 10
    bar.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
    filePanePin(filePaneColumn([bar, PaneSeparator(), slot], fill: slot), in: self)
    slot.show(pages)
  }

  func update(file: ViewerFile, isSelected selected: Bool) {
    let changed = seq != file.seq
    if changed {
      seq = file.seq
      slot.show(controller.show(file.data) ? pages : unreadable)
    }
    let adopting = selected && (changed || !isSelected)
    isSelected = selected
    if adopting { adopt() }
  }

  func tearDown() { isTornDown = true }

  /// The header's controls are this PDF's.
  private func adopt() {
    controls.clear()
    controls.zoomIn = { [controller] in controller.zoomIn() }
    controls.zoomOut = { [controller] in controller.zoomOut() }
    controls.actualSize = { [controller] in controller.actualSize() }
    controls.zoomToFit = { [controller] in controller.zoomToFit() }
    controls.info = controller.pageCount == 1 ? "1 page" : "\(controller.pageCount) pages"
  }

  private func toggleThumbnails() {
    pages.showsThumbnails.toggle()
    thumbnailsButton.toolTip =
      pages.showsThumbnails ? "Hide the page thumbnails" : "Show the page thumbnails"
    thumbnailsButton.setAccessibilityLabel(thumbnailsButton.toolTip)
  }

  private func applyBar() {
    let outline = controller.outline
    let labels = outline.map { String(repeating: "    ", count: $0.depth) + $0.label }
    if labels != outlineShown {
      outlineShown = labels
      let menu = NSMenu()
      // A pull-down's first item is its face.
      let face = NSMenuItem()
      face.image = NSImage(
        systemSymbolName: "list.bullet.indent", accessibilityDescription: "Outline")
      menu.addItem(face)
      for (index, label) in labels.enumerated() {
        let item = NSMenuItem(title: label, action: #selector(goToOutline(_:)), keyEquivalent: "")
        item.target = self
        item.tag = index
        menu.addItem(item)
      }
      outlineButton.menu = menu
      outlineButton.isHidden = outline.isEmpty
    }
    let count = controller.matchCount
    let query = searchField.stringValue
    if count > 0 {
      matchLabel.stringValue = "\(controller.matchIndex) of \(count)"
    } else if !query.isEmpty, searchedQuery == query {
      matchLabel.stringValue = "Not found"
    }
    matchLabel.isHidden = count == 0 && (query.isEmpty || searchedQuery != query)
    previousButton.isHidden = count == 0
    nextButton.isHidden = count == 0
  }

  @objc private func goToOutline(_ item: NSMenuItem) {
    let outline = controller.outline
    guard outline.indices.contains(item.tag) else { return }
    controller.go(to: outline[item.tag])
  }

  @objc private func submitSearch() {
    let query = searchField.stringValue
    if query.isEmpty {
      searchedQuery = ""
      controller.find("")
    } else if searchedQuery == query, controller.matchCount > 0 {
      controller.findNext()
    } else {
      searchedQuery = query
      controller.find(query)
    }
    applyBar()
  }

  func controlTextDidChange(_ notification: Notification) {
    if searchField.stringValue.isEmpty {
      searchedQuery = ""
      controller.find("")
    }
    applyBar()
  }

  /// ⌘F, while this viewer is the one showing: to the search field.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if isSelected, EditorKeyEquivalent.matches(event, key: "f", modifiers: .command) {
      return window?.makeFirstResponder(searchField) ?? false
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// A PDF's pages, its thumbnails 112 pt wide beside them while they show.
@MainActor
final class PDFPagesView: NSView {
  private let thumbnails: NSView
  private let separator = PaneSeparator()
  private let pdfView: NSView
  var showsThumbnails = true {
    didSet {
      thumbnails.isHidden = !showsThumbnails
      separator.isHidden = !showsThumbnails
      needsLayout = true
    }
  }

  init(thumbnails: NSView, pdfView: NSView) {
    self.thumbnails = thumbnails
    self.pdfView = pdfView
    super.init(frame: .zero)
    for view in [thumbnails, separator, pdfView] {
      view.translatesAutoresizingMaskIntoConstraints = true
      addSubview(view)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var isFlipped: Bool { true }

  override func layout() {
    super.layout()
    let side: CGFloat = showsThumbnails ? 112 : 0
    thumbnails.frame = NSRect(x: 0, y: 0, width: side, height: bounds.height)
    separator.frame = NSRect(x: side, y: 0, width: showsThumbnails ? 1 : 0, height: bounds.height)
    let left = showsThumbnails ? side + 1 : 0
    pdfView.frame = NSRect(x: left, y: 0, width: max(bounds.width - left, 0), height: bounds.height)
  }
}

// MARK: - Images

/// An image file decoded for display.
struct ViewerImage {
  let image: NSImage
  /// The file's own size in pixels, whatever was made of it for display.
  let pixelWidth: Int
  let pixelHeight: Int
  /// It plays (an animated GIF).
  let isAnimated: Bool

  /// The longest side a still is drawn from: a larger one is downsampled.
  static let displayLimit = 8192

  var sizeText: String { "\(pixelWidth) × \(pixelHeight)" }

  /// Decodes with ImageIO; nil when it isn't an image it reads. A still over `limit`
  /// pixels on a side is downsampled to it; an animated GIF is kept whole, to play.
  static func decode(_ data: Data, limit: Int = displayLimit) -> ViewerImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      var width = properties[kCGImagePropertyPixelWidth] as? Int,
      var height = properties[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0
    else { return nil }
    // Orientations 5 to 8 are turned on their side: drawn, the sides swap.
    if let orientation = properties[kCGImagePropertyOrientation] as? Int,
      (5...8).contains(orientation)
    {
      swap(&width, &height)
    }
    let type = CGImageSourceGetType(source) as String?
    if type == "com.compuserve.gif", CGImageSourceGetCount(source) > 1,
      let image = NSImage(data: data)
    {
      return ViewerImage(image: image, pixelWidth: width, pixelHeight: height, isAnimated: true)
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), limit),
    ]
    guard let drawn = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return ViewerImage(
      image: NSImage(cgImage: drawn, size: NSSize(width: drawn.width, height: drawn.height)),
      pixelWidth: width, pixelHeight: height, isAnimated: false)
  }
}

/// Keeps a document smaller than the scroll view in its middle.
final class CenteringClipView: NSClipView {
  override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
    var rect = super.constrainBoundsRect(proposedBounds)
    guard let document = documentView else { return rect }
    if rect.width > document.frame.width {
      rect.origin.x = (document.frame.width - rect.width) / 2
    }
    if rect.height > document.frame.height {
      rect.origin.y = (document.frame.height - rect.height) / 2
    }
    return rect
  }
}

/// An image in a zoomable scroll view: fitted to the pane until the human zooms, then at
/// the zoom he chose. A new reading keeps the zoom and the place.
@MainActor
@Observable
final class ImageViewerController {
  @ObservationIgnored let scrollView = NSScrollView()
  @ObservationIgnored private let imageView = NSImageView()
  private(set) var shown: ViewerImage?
  /// Fitted to the pane (and refitted as the pane resizes), not at a chosen zoom.
  private(set) var fits = true
  @ObservationIgnored private var observers: [any NSObjectProtocol] = []

  init() {
    scrollView.contentView = CenteringClipView()
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.allowsMagnification = true
    scrollView.minMagnification = 0.01
    scrollView.maxMagnification = 32
    imageView.imageScaling = .scaleAxesIndependently
    imageView.animates = true
    scrollView.documentView = imageView
    scrollView.postsFrameChangedNotifications = true
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: NSView.frameDidChangeNotification, object: scrollView, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.refit() }
      })
    observers.append(
      center.addObserver(
        forName: NSScrollView.didEndLiveMagnifyNotification, object: scrollView, queue: .main
      ) { [weak self] _ in
        // A pinch: the zoom is his now.
        MainActor.assumeIsolated { self?.fits = false }
      })
  }

  isolated deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  var magnification: CGFloat { scrollView.magnification }

  /// Shows a reading of the file; false when it isn't an image ImageIO reads.
  @discardableResult
  func show(_ data: Data) -> Bool {
    guard let image = ViewerImage.decode(data) else { return false }
    shown = image
    imageView.image = image.image
    // 1:1 is a pixel of the file to a pixel of the screen.
    let scale = scrollView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    let size = NSSize(
      width: CGFloat(image.pixelWidth) / scale, height: CGFloat(image.pixelHeight) / scale)
    if imageView.frame.size != size { imageView.setFrameSize(size) }
    refit()
    return true
  }

  func zoomToFit() {
    fits = true
    refit()
  }

  func actualSize() { zoom(to: 1) }
  func zoomIn() { zoom(to: scrollView.magnification * 1.25) }
  func zoomOut() { zoom(to: scrollView.magnification / 1.25) }

  private func zoom(to magnification: CGFloat) {
    fits = false
    let visible = scrollView.documentVisibleRect
    scrollView.setMagnification(
      magnification, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
  }

  /// The largest zoom, up to 1:1, at which the whole image shows.
  private func refit() {
    guard fits else { return }
    let size = imageView.frame.size
    let pane = scrollView.frame.size
    guard size.width > 0, size.height > 0, pane.width > 0, pane.height > 0 else { return }
    scrollView.magnification = min(pane.width / size.width, pane.height / size.height, 1)
  }
}

/// An image file: the scroll view, or why it can't show.
@MainActor
final class ImageViewerView: FileContentSlot, ViewerFormatView {
  let controller = ImageViewerController()
  private let controls: ViewerControls
  private var seq: Int?
  private var isSelected = false
  private lazy var unreadable = FileNoticeView(
    .init(title: "Can't show this image", symbol: "photo", text: "ImageIO couldn't read it."))

  init(controls: ViewerControls) {
    self.controls = controls
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func update(file: ViewerFile, isSelected selected: Bool) {
    let changed = seq != file.seq
    if changed {
      seq = file.seq
      show(controller.show(file.data) ? controller.scrollView : unreadable)
    }
    let adopting = selected && !isSelected
    isSelected = selected
    if adopting {
      adopt()
    } else if changed, selected {
      controls.info = controller.shown?.sizeText
    }
  }

  func tearDown() {}

  private func adopt() {
    controls.clear()
    controls.zoomIn = { [controller] in controller.zoomIn() }
    controls.zoomOut = { [controller] in controller.zoomOut() }
    controls.actualSize = { [controller] in controller.actualSize() }
    controls.zoomToFit = { [controller] in controller.zoomToFit() }
    controls.info = controller.shown?.sizeText
  }
}

// MARK: - Quick Look

/// The temporary copies Quick Look previews from: one folder per viewer under MACS's
/// cache (`~/.cache/fx-macroscope/viewers/`), holding the file under its own name.
/// The copy is the bytes the viewer session sent, not the file on disk.
@MainActor
enum ViewerCopies {
  /// Where the copies go; a test points it elsewhere.
  static var directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".cache/fx-macroscope/viewers", isDirectory: true)
  /// Copies a run before this one left (a crash) are cleared before the first is made.
  private static var cleared = false

  /// Writes a viewer's file and says where; nil when it can't be written.
  static func write(_ data: Data, name: String, for id: UUID) -> URL? {
    let files = FileManager.default
    if !cleared {
      cleared = true
      try? files.removeItem(at: directory)
    }
    let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
    do {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appendingPathComponent(name.isEmpty ? "file" : name)
      try data.write(to: url, options: .atomic)
      return url
    } catch {
      return nil
    }
  }

  /// A viewer closed: its copy goes.
  static func remove(for id: UUID) {
    try? FileManager.default.removeItem(
      at: directory.appendingPathComponent(id.uuidString, isDirectory: true))
  }
}

/// Any other file, as Finder's spacebar shows it: Quick Look, from a temporary copy.
@MainActor
final class QuickLookViewerView: FileContentSlot, ViewerFormatView {
  private let id: UUID
  private let controls: ViewerControls
  private let preview: QLPreviewView? = QLPreviewView(frame: .zero, style: .normal)
  private var seq: Int?
  private var isSelected = false
  private lazy var uncopied = FileNoticeView(
    .init(
      title: "Can't preview this file", symbol: "doc",
      text: "Its temporary copy for Quick Look couldn't be made."))

  init(id: UUID, controls: ViewerControls) {
    self.id = id
    self.controls = controls
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func update(file: ViewerFile, isSelected selected: Bool) {
    if seq != file.seq {
      seq = file.seq
      show(file)
    }
    if selected, !isSelected { controls.clear() }
    isSelected = selected
  }

  func tearDown() {}

  private func show(_ file: ViewerFile) {
    guard let preview, let url = ViewerCopies.write(file.data, name: file.name, for: id) else {
      show(uncopied)
      return
    }
    show(preview)
    if let shown = preview.previewItem, shown.previewItemURL == url {
      preview.refreshPreviewItem()
    } else {
      preview.previewItem = url as NSURL
    }
  }
}
