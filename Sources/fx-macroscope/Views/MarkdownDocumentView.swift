import AppKit
import Foundation
import MacsEditor
import MacsShared
import MacsSharedCore
import MacsSharedSwiftUI
import MacsTerminal
import Markdown

/// A Markdown file, drawn as a page: the transcript's blocks with a document's
/// headings, its pictures (asked for through `image`), and links handed to `open`.
/// AppKit (macs-5): one read-only `NSTextView` (TextKit 1), so the whole page selects,
/// copies and reads out to VoiceOver as one text.
///
/// - **Pictures:** a relative source goes to `image`, which answers with the file's
///   bytes or nil. A web picture is never fetched: its alt text shows, as a link.
/// - **Links:** an `#anchor` scrolls to its heading; everything else goes to `open`
///   as the document wrote it (a web address, or a path relative to the document). An
///   `#anchor` the document has no heading for is plain text.
/// - **Link menu:** with `linkMenu` set, a right-click on a link draws its plan: its
///   row's menu, or the menu of a link with no row, then Copy Link (021502).
/// - **Reloads:** a new `markdown` redraws in place, the scroll position kept; a new
///   `revision` also asks for the pictures again.
/// - **Heading path** (macs-7): once the page scrolls, a bar over its top names the
///   headings the top line sits under; a click on one goes to it, just under the bar.
@MainActor
final class MarkdownDocumentView: NSView, NSTextViewDelegate {
  /// Asks for a picture beside the document, by its path; nil when it can't be had.
  var image: @MainActor (String) async -> Data?
  /// A link that leaves the page, and how it was clicked (`LinkClick`, 045514).
  var open: @MainActor (String, LinkClick) -> Void
  /// The right-click menu for a link; nil keeps the text's own menu.
  var linkMenu: LinkMenu?
  /// The hover pop-up for a link that leaves the page, by its text (085434); nil for
  /// none. An `#anchor` never gets one: it only scrolls.
  var hoverContent: @MainActor (String) -> LinkHoverContent? = { _ in nil }
  /// Asks the viewer process which file a `wiki:` link names; returns when the answer is
  /// held (092459). `isMissing` then reads it.
  var awaitLink: @MainActor (String) async -> Void = { _ in }
  /// Whether a link, by its text, leads to a file that is missing: it is then drawn red
  /// (085313). Asked each time the page is drawn.
  var isMissing: @MainActor (String) -> Bool = { _ in false }

  private let scrollView = NSScrollView()
  private let textView: MarkdownPageTextView
  private let headingPath = HeadingPathModel()
  private lazy var bar = HeadingPathBarView(model: headingPath) { [weak self] ordinal in
    self?.goToHeading(ordinal)
  }

  private var markdown: String?
  private var revision = 0
  private var blocks: [MarkdownBlock] = []
  private var anchors: [Int: String] = [:]
  private var headings: [HeadingPathHeading] = []
  /// Each block's characters, by its index.
  private var ranges: [Int: NSRange] = [:]
  /// The headings' tops in the text view, worked out once per layout.
  private var headingTops: [Int: CGFloat]?
  private var pictures: [String: MarkdownPagePicture] = [:]
  /// The revision each picture was last asked for at, by its source.
  private var asked: [String: Int] = [:]
  /// The revision each wiki link was last asked for at, and whether a redraw is waiting.
  private var askedLinks: [String: Int] = [:]
  private var redrawScheduled = false
  private var loads: [String: Task<Void, Never>] = [:]
  private var scrollObserver: NSObjectProtocol?
  private var isTornDown = false

  init(
    image: @escaping @MainActor (String) async -> Data? = { _ in nil },
    open: @escaping @MainActor (String, LinkClick) -> Void = { _, _ in }
  ) {
    self.image = image
    self.open = open
    let storage = NSTextStorage()
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = true
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    textView = MarkdownPageTextView(frame: .zero, textContainer: container)
    super.init(frame: .zero)

    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = true
    textView.drawsBackground = false
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    // Only the cursor: a link's colour is the text's own (`inline`: the standard blue, or
    // `MissingLink.color` for a link to a missing file, 085313), which this would override.
    textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
    textView.delegate = self
    textView.hoverContent = { [weak self] link in
      guard let self, let text = Self.linkText(link), !text.hasPrefix("#") else { return nil }
      return self.hoverContent(text)
    }
    textView.widthChanged = { [weak self] in self?.layoutChanged() }
    textView.setAccessibilityLabel("Document")

    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.documentView = textView
    scrollView.contentView.postsBoundsChangedNotifications = true
    filePanePin(scrollView, in: self)

    bar.translatesAutoresizingMaskIntoConstraints = false
    addSubview(bar)
    NSLayoutConstraint.activate([
      bar.topAnchor.constraint(equalTo: topAnchor),
      bar.leadingAnchor.constraint(equalTo: leadingAnchor),
      bar.trailingAnchor.constraint(equalTo: trailingAnchor),
      bar.heightAnchor.constraint(equalToConstant: HeadingPath.barHeight),
    ])

    scrollObserver = NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.scrolled() }
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `markdown`; a new `revision` asks for its pictures again.
  func show(markdown: String, revision: Int) {
    guard !isTornDown else { return }
    let newRevision = revision != self.revision || self.markdown == nil
    guard markdown != self.markdown || newRevision else { return }
    self.markdown = markdown
    self.revision = revision
    blocks = MarkdownBlocks.parseDocument(markdown)
    anchors = Self.anchors(of: blocks)
    headings = Self.headings(of: blocks)
    headingPath.set(headings: headings)
    render()
    askForPictures()
    askForLinks()
  }

  /// Stops its loads, its scroll watch and its bar; it shows nothing more.
  func tearDown() {
    isTornDown = true
    loads.values.forEach { $0.cancel() }
    loads = [:]
    if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    scrollObserver = nil
    bar.tearDown()
  }

  /// The page's text, for tests.
  var text: NSAttributedString { textView.attributedString() }
  /// The page's text view and how far it is scrolled, for tests.
  var pageTextView: NSTextView { textView }
  var scrollOffset: CGFloat { scrollView.contentView.bounds.minY }

  // MARK: Drawing

  /// How many times the page was drawn, for tests.
  private(set) var renders = 0

  private func render() {
    renders += 1
    let built = MarkdownPageText.build(blocks, anchors: Set(anchors.values), pictures: pictures)
    ranges = built.ranges
    textView.textStorage?.setAttributedString(markMissingLinks(in: built.text))
    layoutChanged()
  }

  /// The text with each link to a missing file in `MissingLink.color` (085313); a path is
  /// asked once per drawing.
  private func markMissingLinks(in built: NSAttributedString) -> NSAttributedString {
    var answers: [String: Bool] = [:]
    var marked: NSMutableAttributedString?
    built.enumerateAttribute(.link, in: NSRange(location: 0, length: built.length)) { value, range, _ in
      guard let link = value as? String else { return }
      let missing = answers[link] ?? isMissing(link)
      answers[link] = missing
      guard missing else { return }
      let result = marked ?? NSMutableAttributedString(attributedString: built)
      result.addAttribute(.foregroundColor, value: MissingLink.color, range: range)
      marked = result
    }
    return marked ?? built
  }

  /// Asks for each `wiki:` link of the page not yet asked at this revision; answers that
  /// land together redraw once, on the next main-loop turn.
  private func askForLinks() {
    var links: [String] = []
    let text = textView.attributedString()
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
      guard let link = value as? String, link.hasPrefix(WikiLink.scheme) else { return }
      if !links.contains(link) { links.append(link) }
    }
    for link in links where askedLinks[link] != revision {
      askedLinks[link] = revision
      Task { [weak self, awaitLink] in
        await awaitLink(link)
        guard let self, !self.isTornDown else { return }
        self.redrawSoon()
      }
    }
  }

  private func redrawSoon() {
    guard !redrawScheduled else { return }
    redrawScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.redrawScheduled = false
      if !self.isTornDown { self.render() }
    }
  }

  private func askForPictures() {
    for block in blocks {
      guard case .image(let source, _) = block.kind, Self.isLocal(source), asked[source] != revision else { continue }
      asked[source] = revision
      if pictures[source] == nil { pictures[source] = .loading }
      // The link is a URL's text: the path the viewer is asked for is its decoded form.
      let decoded = source.removingPercentEncoding ?? source
      let path = decoded.split(separator: "#").first.map(String.init) ?? decoded
      loads[source]?.cancel()
      loads[source] = Task { [weak self, image] in
        let data = await image(path)
        guard !Task.isCancelled, let self, !self.isTornDown else { return }
        self.loaded(source, data: data)
      }
    }
  }

  private func loaded(_ source: String, data: Data?) {
    loads[source] = nil
    if let data, let picture = NSImage(data: data), picture.size.width > 0 {
      pictures[source] = .shown(picture)
    } else if case .shown = pictures[source] {
      // The picture it had stays up over a reload that fails.
      return
    } else {
      pictures[source] = .failed
    }
    render()
  }

  // MARK: The heading path

  private func layoutChanged() {
    headingTops = nil
    scrolled()
    headingPath.refreshFromTops()
  }

  private func scrolled() {
    guard !isTornDown else { return }
    let offset = scrollView.contentView.bounds.minY
    headingPath.setScrolled(offset > 0.5)
    let tops = headingTops ?? measureTops()
    headingTops = tops
    for (key, top) in tops { headingPath.setTop(top - offset, of: key) }
  }

  private func measureTops() -> [Int: CGFloat] {
    var tops: [Int: CGFloat] = [:]
    for heading in headings {
      if let top = top(ofBlock: heading.key) { tops[heading.key] = top }
    }
    return tops
  }

  /// A block's top in the text view.
  private func top(ofBlock index: Int) -> CGFloat? {
    guard let range = ranges[index], let layout = textView.layoutManager,
      let container = textView.textContainer
    else { return nil }
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
    return rect.minY + textView.textContainerOrigin.y
  }

  private func goToHeading(_ ordinal: Int) {
    guard headings.indices.contains(ordinal) else { return }
    jump(toBlock: headings[ordinal].key)
  }

  /// Scrolls so the block sits just under the heading path's bar, which then shows it.
  private func jump(toBlock index: Int) {
    guard let top = top(ofBlock: index) else { return }
    let clip = scrollView.contentView
    let highest = max(0, textView.frame.height - clip.bounds.height)
    let y = min(max(0, top - HeadingPath.barHeight), highest)
    // Off screen, nothing to animate: it moves at once.
    guard window != nil else {
      clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: y))
      scrollView.reflectScrolledClipView(clip)
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.25
      clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: y))
    }
    scrollView.reflectScrolledClipView(clip)
  }

  // MARK: Links

  func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    guard let text = Self.linkText(link) else { return false }
    if text.hasPrefix("#") {
      let anchor = String(text.dropFirst()).removingPercentEncoding ?? ""
      if let index = anchors.first(where: { $0.value == anchor })?.key { jump(toBlock: index) }
    } else {
      open(text, LinkClick.current)
    }
    return true
  }

  func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
    guard let linkMenu, let storage = view.textStorage, charIndex < storage.length,
      let text = Self.linkText(storage.attribute(.link, at: charIndex, effectiveRange: nil)),
      let url = URL(string: text)
    else { return menu }
    let items = NSMenu()
    items.autoenablesItems = false
    for group in linkMenu.plan(url) {
      if !items.items.isEmpty { items.addItem(.separator()) }
      for entry in group { items.addItem(Self.item(entry, linkMenu)) }
    }
    return items
  }

  /// One entry of a link's plan: Attach Agent a submenu of its agents, Open With ▸ a
  /// submenu of its groups, the rest an item that performs it; greyed with its reason as a
  /// tooltip.
  private static func item(_ entry: RowMenuEntry, _ linkMenu: LinkMenu) -> NSMenuItem {
    let item: NSMenuItem
    if case .adopt(let file, let choices) = entry.run {
      item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
      let submenu = NSMenu()
      for choice in choices {
        submenu.addItem(MarkdownMenuItem(title: choice.title) { linkMenu.adopt(file, choice.session) })
      }
      item.submenu = submenu
    } else if case .submenu(let groups) = entry.run {
      item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
      let submenu = NSMenu()
      submenu.autoenablesItems = false
      for group in groups {
        if !submenu.items.isEmpty { submenu.addItem(.separator()) }
        for sub in group { submenu.addItem(Self.item(sub, linkMenu)) }
      }
      item.submenu = submenu
    } else {
      item = MarkdownMenuItem(title: entry.title) { linkMenu.perform(entry) }
    }
    item.state = entry.state
    MenuSymbols.decorate(item, symbol: MenuSymbols.symbol(for: entry))
    if let reason = entry.disabledReason {
      item.isEnabled = false
      item.toolTip = reason
    }
    return item
  }

  private static func linkText(_ link: Any?) -> String? {
    (link as? String) ?? (link as? URL)?.absoluteString
  }

  // MARK: The document's parts (kept as they were, for the tests)

  /// Each heading block's anchor, by its index: its slug, with `-1`, `-2`… after a
  /// repeat, as GitHub numbers them.
  nonisolated static func anchors(of blocks: [MarkdownBlock]) -> [Int: String] {
    var anchors: [Int: String] = [:]
    var seen: [String: Int] = [:]
    for (index, block) in blocks.enumerated() {
      guard case .heading(_, let text, _) = block.kind else { continue }
      let slug = MarkdownBlocks.slug(text)
      let count = seen[slug, default: 0]
      seen[slug] = count + 1
      anchors[index] = count == 0 ? slug : "\(slug)-\(count)"
    }
    return anchors
  }

  /// The document's headings for the heading path, each keyed by its block's index.
  nonisolated static func headings(of blocks: [MarkdownBlock]) -> [HeadingPathHeading] {
    blocks.enumerated().compactMap { index, block in
      guard case .heading(let level, let text, _) = block.kind else { return nil }
      return HeadingPathHeading(key: index, level: level, title: text)
    }
  }

  /// A heading's jump mark's id: a scroll to it puts the heading just under the bar.
  nonisolated static func jump(_ anchor: String) -> String { "jump-\(anchor)" }

  /// Whether a picture's source is a file beside the document (asked for through the
  /// viewer), not an address with a scheme: those are never fetched.
  nonisolated static func isLocal(_ source: String) -> Bool {
    guard !source.hasPrefix("//"), !source.hasPrefix("#") else { return false }
    guard let colon = source.firstIndex(of: ":") else { return true }
    // A colon after the first `/` is part of a path, not a scheme's.
    return source[..<colon].contains("/")
  }
}

/// The page's text view: its text at most 820 wide, centred, 24 in from each edge.
final class MarkdownPageTextView: LinkPressTextView {
  /// The page's widest text.
  static let widest: CGFloat = 820
  static let margin: CGFloat = 24
  var widthChanged: (() -> Void)?

  override func setFrameSize(_ newSize: NSSize) {
    let changed = newSize.width != frame.width
    if changed {
      let text = min(Self.widest, max(1, newSize.width - 2 * Self.margin))
      textContainerInset = NSSize(width: max(Self.margin, (newSize.width - text) / 2), height: Self.margin)
    }
    // A new width keeps the text in view anchored, which moves a page at its top (the
    // first layout, from no width, moved it 16 points down): one at the top stays there.
    let clip = enclosingScrollView?.contentView
    let wasAtTop = changed && (clip?.bounds.minY ?? 0) <= 0
    super.setFrameSize(newSize)
    if wasAtTop, let clip, clip.bounds.minY != 0 {
      clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: 0))
      enclosingScrollView?.reflectScrolledClipView(clip)
    }
    if changed { widthChanged?() }
  }
}

/// A local picture's state.
enum MarkdownPagePicture {
  case loading
  case shown(NSImage)
  case failed
}

/// A menu item that runs a closure.
final class MarkdownMenuItem: NSMenuItem {
  private let run: @MainActor () -> Void

  init(title: String, run: @escaping @MainActor () -> Void) {
    self.run = run
    super.init(title: title, action: #selector(press), keyEquivalent: "")
    target = self
  }

  required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @MainActor @objc private func press() { run() }
}

/// A picture drawn at most at its natural width, and at most the line's.
final class MarkdownPictureAttachment: NSTextAttachment {
  override func attachmentBounds(
    for textContainer: NSTextContainer?, proposedLineFragment lineFrag: NSRect, glyphPosition position: CGPoint,
    characterIndex charIndex: Int
  ) -> NSRect {
    guard let size = image?.size, size.width > 0 else {
      return super.attachmentBounds(
        for: textContainer, proposedLineFragment: lineFrag, glyphPosition: position, characterIndex: charIndex)
    }
    let width = min(size.width, max(1, lineFrag.width))
    return NSRect(x: 0, y: 0, width: width, height: size.height * width / size.width)
  }
}

/// A Markdown page as one attributed string, in the transcript's style
/// (`StaticMarkdownLayout`'s fonts, tones and gaps) with a document's larger headings:
/// lists by tab stops, quotes and code on the block fill (`NSTextBlock`), tables as
/// `NSTextTable`, local pictures as attachments.
@MainActor
enum MarkdownPageText {
  struct Built {
    let text: NSAttributedString
    /// Each top-level block's characters, by its index.
    let ranges: [Int: NSRange]
  }

  private static var entryGap: CGFloat { CGFloat(TranscriptStyle.entryGap) }
  private static var gap: CGFloat { CGFloat(TranscriptStyle.innerGap) }
  private static var indent: CGFloat { CGFloat(TranscriptStyle.indent) }
  private static var railGap: CGFloat { CGFloat(TranscriptStyle.railGap) }
  private static var padding: CGFloat { CGFloat(TranscriptStyle.blockPadding) }
  private static var fill: NSColor { .labelColor.withAlphaComponent(CGFloat(TranscriptStyle.blockFillOpacity)) }
  private static var hairline: NSColor { .labelColor.withAlphaComponent(CGFloat(TranscriptStyle.hairlineOpacity)) }

  static func build(
    _ blocks: [MarkdownBlock], anchors: Set<String>, pictures: [String: MarkdownPagePicture]
  ) -> Built {
    let text = NSMutableAttributedString()
    var ranges: [Int: NSRange] = [:]
    for (index, block) in blocks.enumerated() {
      let start = text.length
      append(block, indent: 0, after: entryGap, anchors: anchors, pictures: pictures, to: text)
      ranges[index] = NSRange(location: start, length: text.length - start)
    }
    // No line after the last block.
    if text.string.hasSuffix("\n") { text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1)) }
    return Built(text: text, ranges: ranges)
  }

  /// A heading's size on a page: larger than a transcript answer's.
  static let headingWeight = NSFont.Weight.bold

  static func headingFont(level: Int) -> NSFont {
    let style: NSFont.TextStyle =
      switch level {
      case 1: .largeTitle
      case 2: .title1
      case 3: .title2
      case 4: .title3
      default: .headline
      }
    return .systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: headingWeight)
  }

  // MARK: Blocks

  private static func append(
    _ block: MarkdownBlock, indent left: CGFloat, after: CGFloat, anchors: Set<String>,
    pictures: [String: MarkdownPagePicture], to text: NSMutableAttributedString
  ) {
    let body = StaticMarkdownLayout.bodyFont
    switch block.kind {
    case .heading(let level, _, let runs):
      let font = headingFont(level: level)
      let style = paragraph(font, indent: left, after: after)
      style.paragraphSpacingBefore = level <= 2 ? 8 : 2
      text.append(line(inline(runs, size: font.pointSize, base: font, anchors: anchors, weight: headingWeight), style))
    case .paragraph(let runs):
      text.append(line(inline(runs, size: StaticMarkdownLayout.bodySize, base: body, anchors: anchors), paragraph(body, indent: left, after: after)))
    case .bulletList(let items):
      list(TranscriptBlockView.bulleted(items), indent: left, after: after, anchors: anchors, pictures: pictures, to: text)
    case .numberedList(let items):
      list(TranscriptBlockView.numbered(items), indent: left, after: after, anchors: anchors, pictures: pictures, to: text)
    case .quote(let runs):
      let box = filledBox(indent: left, after: after)
      text.append(line(inline(runs, size: StaticMarkdownLayout.bodySize, base: body, anchors: anchors), paragraph(body, in: box)))
    case .code(let language, let code):
      let box = filledBox(indent: left, after: after)
      if let language {
        let font = StaticMarkdownLayout.secondaryFont
        let style = paragraph(font, in: box)
        style.paragraphSpacing = gap
        text.append(line(NSAttributedString(string: language, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]), style))
      }
      let font = StaticMarkdownLayout.codeFont
      let lines = code.hasSuffix("\n") ? String(code.dropLast()) : code
      text.append(line(NSAttributedString(string: lines, attributes: [.font: font, .foregroundColor: NSColor.labelColor]), paragraph(font, in: box)))
    case .table(let header, let alignments, let rows):
      table(header: header, alignments: alignments, rows: rows, indent: left, after: after, anchors: anchors, to: text)
    case .image(let source, let alt):
      picture(source: source, alt: alt, state: pictures[source], indent: left, after: after, anchors: anchors, to: text)
    case .rule:
      let rule = NSTextBlock()
      rule.setContentWidth(100, type: .percentageValueType)
      rule.setValue(1, type: .absoluteValueType, for: .height)
      rule.backgroundColor = hairline
      rule.setWidth(left, type: .absoluteValueType, for: .margin, edge: .minX)
      rule.setWidth(after, type: .absoluteValueType, for: .margin, edge: .maxY)
      let font = NSFont.systemFont(ofSize: 1)
      let style = NSMutableParagraphStyle()
      style.textBlocks = [rule]
      style.minimumLineHeight = 1
      style.maximumLineHeight = 1
      text.append(line(NSAttributedString(string: "\u{00A0}", attributes: [.font: font]), style))
    }
  }

  /// A list (`TranscriptListView`): each item one paragraph, its marker right-aligned in a
  /// column one indent wide, `railGap` before the text; a finished task's text dimmed;
  /// nested blocks under the item, one indent in.
  private static func list(
    _ rows: [(marker: String, item: MarkdownBlock.Kind.Item)], indent left: CGFloat, after: CGFloat,
    anchors: Set<String>, pictures: [String: MarkdownPagePicture], to text: NSMutableAttributedString
  ) {
    let body = StaticMarkdownLayout.bodyFont
    let textX = left + indent + railGap
    for (index, row) in rows.enumerated() {
      let last = index == rows.count - 1
      let task = row.item.task
      let tone = TranscriptBlockView.markerTone(marker: row.marker, task: task)
      let style = paragraph(body, indent: textX, after: last && row.item.nested.isEmpty ? after : gap)
      style.firstLineHeadIndent = left
      style.tabStops = [
        NSTextTab(textAlignment: .right, location: left + indent), NSTextTab(textAlignment: .left, location: textX),
      ]
      let item = NSMutableAttributedString(
        string: "\t\(row.marker)\t",
        attributes: [.font: body, .foregroundColor: StaticTranscriptStyle.color(tone)])
      item.append(
        inline(
          row.item.runs, size: StaticMarkdownLayout.bodySize, base: body, anchors: anchors,
          color: task?.isFinished == true ? .secondaryLabelColor : .labelColor))
      text.append(line(item, style))
      for (nestedIndex, nested) in row.item.nested.enumerated() {
        let lastNested = last && nestedIndex == row.item.nested.count - 1
        append(
          nested, indent: left + indent, after: lastNested ? after : gap, anchors: anchors, pictures: pictures,
          to: text)
      }
    }
  }

  /// A GFM table (`TranscriptTableView`): cells padded `blockPadding` across and half that
  /// up and down, the header semibold, a hairline between rows, on the block fill.
  private static func table(
    header: [[MarkdownBlock.Run]], alignments: [MarkdownBlock.Alignment], rows: [[[MarkdownBlock.Run]]],
    indent left: CGFloat, after: CGFloat, anchors: Set<String>, to text: NSMutableAttributedString
  ) {
    let all = [header] + rows
    let columns = all.map(\.count).max() ?? 0
    guard columns > 0 else { return }
    let table = NSTextTable()
    table.numberOfColumns = columns
    table.layoutAlgorithm = .automaticLayoutAlgorithm
    table.collapsesBorders = true
    table.setContentWidth(100, type: .percentageValueType)
    table.backgroundColor = fill
    table.setWidth(left, type: .absoluteValueType, for: .margin, edge: .minX)
    table.setWidth(after, type: .absoluteValueType, for: .margin, edge: .maxY)
    for (rowIndex, row) in all.enumerated() {
      let font = rowIndex == 0 ? StaticMarkdownLayout.headerFont : StaticMarkdownLayout.secondaryFont
      for column in 0..<columns {
        let cell = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
        cell.setWidth(padding, type: .absoluteValueType, for: .padding, edge: .minX)
        cell.setWidth(padding, type: .absoluteValueType, for: .padding, edge: .maxX)
        cell.setWidth(padding / 2, type: .absoluteValueType, for: .padding, edge: .minY)
        cell.setWidth(padding / 2, type: .absoluteValueType, for: .padding, edge: .maxY)
        if rowIndex < all.count - 1 {
          cell.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
          cell.setBorderColor(hairline, for: .maxY)
        }
        let style = paragraph(font, in: cell)
        style.alignment =
          switch column < alignments.count ? alignments[column] : .leading {
          case .leading: .natural
          case .center: .center
          case .trailing: .right
          }
        let content = column < row.count ? row[column] : []
        text.append(line(inline(content, size: StaticMarkdownLayout.secondarySize, base: font, anchors: anchors), style))
      }
    }
  }

  /// A picture: a local one as itself once it has come, its alt text (with a symbol)
  /// until then or when it can't be had; a web one as its alt text, a link.
  private static func picture(
    source: String, alt: String, state: MarkdownPagePicture?, indent left: CGFloat, after: CGFloat,
    anchors: Set<String>, to text: NSMutableAttributedString
  ) {
    let body = StaticMarkdownLayout.bodyFont
    let style = paragraph(body, indent: left, after: after)
    let label = alt.isEmpty ? source : alt
    guard MarkdownDocumentView.isLocal(source) else {
      let link = [MarkdownBlock.Run(text: label, linkDestination: source)]
      text.append(line(inline(link, size: StaticMarkdownLayout.bodySize, base: body, anchors: anchors), style))
      return
    }
    if case .shown(let image) = state {
      // Its own height, not the body's line.
      style.minimumLineHeight = 0
      style.maximumLineHeight = 0
      image.accessibilityDescription = alt
      let attachment = MarkdownPictureAttachment()
      attachment.image = image
      text.append(line(NSAttributedString(attachment: attachment), style))
      return
    }
    let failed: Bool = if case .failed = state { true } else { false }
    let shown = NSMutableAttributedString()
    if let symbol = NSImage(
      systemSymbolName: failed ? "photo.badge.exclamationmark" : "photo", accessibilityDescription: nil)
    {
      let attachment = NSTextAttachment()
      attachment.image = symbol.withSymbolConfiguration(.init(pointSize: body.pointSize, weight: .regular))
      shown.append(NSAttributedString(attachment: attachment))
      shown.append(NSAttributedString(string: " "))
    }
    shown.append(NSAttributedString(string: label))
    shown.addAttributes(
      [.font: body, .foregroundColor: NSColor.secondaryLabelColor], range: NSRange(location: 0, length: shown.length))
    text.append(line(shown, style))
  }

  // MARK: Parts

  /// Inline runs (`StaticMarkdownLayout.attributed`) with each link a real one: its
  /// destination as `.link`, which the text view draws in the accent; an `#anchor` the
  /// document has no heading for is plain text.
  private static func inline(
    _ runs: [MarkdownBlock.Run], size: CGFloat, base: NSFont, anchors: Set<String>, color: NSColor = .labelColor,
    weight: NSFont.Weight = .regular
  ) -> NSAttributedString {
    let text = NSMutableAttributedString(
      attributedString: StaticMarkdownLayout.attributed(
        runs, size: size, base: base, color: color, weight: weight))
    text.enumerateAttribute(StaticLink.key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let link = value as? StaticLink, case .url(let destination) = link.target else { return }
      text.removeAttribute(StaticLink.key, range: range)
      if let url = URL(string: destination), !LinkActivity.isActive(url, anchors: anchors) {
        text.addAttribute(.foregroundColor, value: color, range: range)
      } else {
        text.addAttribute(.link, value: destination, range: range)
      }
    }
    return text
  }

  /// One paragraph of `font`, `indent` in, `after` below it.
  private static func paragraph(_ font: NSFont, indent: CGFloat, after: CGFloat) -> NSMutableParagraphStyle {
    let style = (StaticMarkdownLayout.lineStyle(font).mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
    style.firstLineHeadIndent = indent
    style.headIndent = indent
    style.paragraphSpacing = after
    return style
  }

  /// One paragraph of `font` in a box.
  private static func paragraph(_ font: NSFont, in box: NSTextBlock) -> NSMutableParagraphStyle {
    let style = paragraph(font, indent: 0, after: 0)
    style.textBlocks = [box]
    return style
  }

  /// The one block treatment (`transcriptBlock()`): the content `padding` in, on the
  /// block fill, full width.
  private static func filledBox(indent: CGFloat, after: CGFloat) -> NSTextBlock {
    let box = NSTextBlock()
    box.setContentWidth(100, type: .percentageValueType)
    box.backgroundColor = fill
    box.setWidth(padding, type: .absoluteValueType, for: .padding)
    box.setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
    box.setWidth(after, type: .absoluteValueType, for: .margin, edge: .maxY)
    return box
  }

  /// `content` as a paragraph of `style`, ended by a newline.
  private static func line(_ content: NSAttributedString, _ style: NSParagraphStyle) -> NSAttributedString {
    let line = NSMutableAttributedString(attributedString: content)
    // The newline in the last character's font, so the paragraph's last line keeps its height.
    var end: [NSAttributedString.Key: Any] = [:]
    if content.length > 0 {
      end[.font] = content.attribute(.font, at: content.length - 1, effectiveRange: nil)
    }
    line.append(NSAttributedString(string: "\n", attributes: end))
    line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
    return line
  }
}
