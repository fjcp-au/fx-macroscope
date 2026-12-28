import AppKit
import MacsShared
import MacsSharedSwiftUI
import MacsSharedCore

// The static AppKit transcript's look, in one place: `TranscriptStyle`'s numbers (scopekit)
// and the SwiftUI views' fonts and colours as `NSFont` and `NSColor`, a text measurer that
// gives SwiftUI's line heights, and `StaticPaintedRow`, a row drawn from a list of items
// (text, symbols, fills, hairlines) that most rows can be. Row writers may use any of it.
//
// Every colour here is a dynamic system colour (or one derived from one), resolved when a
// row draws, so a row follows the appearance (dark and light) with no rebuild.

@MainActor
enum StaticTranscriptStyle {
  // MARK: Sizes

  /// The body size (the Mac's 13) and the one secondary size (11).
  static let bodySize = CGFloat(MacTranscriptStyle.style.bodySize)
  static let secondarySize = CGFloat(MacTranscriptStyle.style.secondarySize)

  static let indent = CGFloat(TranscriptStyle.indent)
  static let chevronWidth = CGFloat(TranscriptStyle.chevronWidth)
  static let railGap = CGFloat(TranscriptStyle.railGap)
  /// Between every two entries, whatever their kinds (`svg:132`, `svg:264`; 020349): macs's
  /// own, not scopekit's `entryGap` (12) and `lineGap` (5), which FXIsoscope keeps.
  nonisolated static let entryGap: CGFloat = 8
  /// The transcript column's padding, on every side (`svg:132`, `svg:221`).
  nonisolated static let columnPadding: CGFloat = 16
  /// A cell's text inset from its left and right edges (`svg:181`, `svg:199`).
  nonisolated static let cellPadding: CGFloat = 12
  /// One line of a cell: a one-line cell, and each command's row of a run-shell (`svg:132`,
  /// `svg:148`).
  nonisolated static let cellRowHeight: CGFloat = 38
  /// A cell's tag: its width, the icon's x and the tool name's x (`svg:58-60`, `svg:134-135`).
  nonisolated static let tagWidth: CGFloat = 118
  nonisolated static let tagIconX: CGFloat = 10
  nonisolated static let tagNameX: CGFloat = 30
  /// Where a cell's details start, and its result mark's x from the cell's right edge
  /// (`svg:136-137`: 130, and 582 in a 608-wide cell).
  nonisolated static let detailX: CGFloat = 130
  nonisolated static let markInset: CGFloat = 26
  /// A one-line cell's first baseline (`svg:135-136`).
  nonisolated static let cellBaseline: CGFloat = 23
  /// A glyph's side (`svg:134`).
  nonisolated static let glyphSide: CGFloat = 14
  /// A one-line cell's icon top: 1 pt above centre, as the mockup draws it (`svg:134`).
  nonisolated static let oneLineIconY: CGFloat = 11
  /// The result mark's top in each row of a cell (`svg:137`, `svg:153`).
  nonisolated static let markTop: CGFloat = 12
  /// The unsandboxed badge's offset from the icon's top left (`svg:101-105`).
  nonisolated static let badgeOffset = CGPoint(x: 7, y: 6)
  static let innerGap = CGFloat(TranscriptStyle.innerGap)
  static let blockPadding = CGFloat(TranscriptStyle.blockPadding)
  static let cornerRadius = CGFloat(TranscriptStyle.cornerRadius)
  /// SwiftUI's `Label`: the gap between its icon and its title, measured on the Mac at both
  /// sizes (11 and 13 pt).
  static let labelGap: CGFloat = 8

  /// What the SwiftUI row root put round every row (deleted in macs-5), and this keeps:
  /// one indent either side, half the entry gap above and below. The container applies it; a row lays out its content only, at the
  /// width inside it.
  static let rowInsets = NSEdgeInsets(
    top: entryGap / 2, left: columnPadding, bottom: entryGap / 2, right: columnPadding)

  // MARK: Fonts (TranscriptStyle+SwiftUI's)

  /// Prose: `style.body`.
  static let body = NSFont.systemFont(ofSize: bodySize)
  static let bodyBold = NSFont.systemFont(ofSize: bodySize, weight: .bold)
  /// Quiet text: `style.secondary`.
  static let secondary = NSFont.systemFont(ofSize: secondarySize)
  static let secondaryItalic = italic(secondary)
  /// `style.secondary` with `.monospacedDigit()`.
  static let secondaryDigits = NSFont.monospacedDigitSystemFont(ofSize: secondarySize, weight: .regular)

  /// A heading: the body size, bold for levels 1 and 2, semibold below.
  static func heading(level: Int) -> NSFont {
    NSFont.systemFont(
      ofSize: bodySize, weight: TranscriptStyle.headingWeight(level: level) == .bold ? .bold : .semibold)
  }

  /// The font in italic (SwiftUI's `.italic()`).
  static func italic(_ font: NSFont) -> NSFont {
    let descriptor = font.fontDescriptor.withSymbolicTraits(
      font.fontDescriptor.symbolicTraits.union(.italic))
    return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
  }

  // MARK: Colours (TranscriptStyle.Tone's, and the fills)

  /// A tone's colour, as SwiftUI's `Tone.color` draws it on the Mac: `.accent` (a file
  /// link, a `.link` button) is the standard blue.
  static func color(_ tone: TranscriptStyle.Tone) -> NSColor {
    switch tone {
    case .primary: .labelColor
    case .secondary: .secondaryLabelColor
    case .accent: StandardBlue.nsColor
    case .problem: .systemRed
    case .caution: .systemYellow
    case .added: added
    }
  }

  /// A colour at a share of its alpha, per appearance. (`withAlphaComponent` on a system
  /// colour keeps the appearance it was first resolved in: a light hairline in dark mode.)
  static func dynamic(_ base: NSColor, alpha: CGFloat) -> NSColor {
    NSColor(name: nil) { appearance in
      var result = base
      appearance.performAsCurrentDrawingAppearance {
        let resolved = base.usingColorSpace(.sRGB) ?? base
        result = resolved.withAlphaComponent(resolved.alphaComponent * alpha)
      }
      return result
    }
  }

  /// Green at 0.8: a diff's added lines.
  static let added = dynamic(.systemGreen, alpha: 0.8)

  /// A disabled control's content (the compaction row with no summary).
  static let disabled = NSColor.tertiaryLabelColor
  /// `Color.transcriptBlockFill`: code, tool output, a quote, a table.
  static let blockFill = dynamic(.labelColor, alpha: TranscriptStyle.blockFillOpacity)

  // MARK: The palette (020349)

  // The locked mockup's colours and sizes (`docs/designs/mockups/2026-12-22-113518-
  // transcript-mockup.svg` in fx-agents-arch; arch's 020349 design, "The palette"), in one
  // home: every transcript, panel and approval-card file reads them from here. A part with a
  // fill of its own uses the same colour in both appearances; the four drawn straight on the
  // column's background follow the appearance.

  /// An sRGB colour from its hex, at an alpha.
  static func hex(_ value: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(
      srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
      blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
  }

  /// A colour per appearance: `dark` under a dark appearance, else `light`.
  static func appearance(dark: NSColor, light: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    }
  }

  /// Every grey cell, and its outline (`svg:4`).
  static let cellFill = hex(0x2C2C2E)
  static let cellStroke = hex(0xFFFFFF, alpha: 0.15)
  /// A grey cell under the pointer (`svg:5`).
  static let hoverFill = hex(0x3A3A3C)
  static let hoverStroke = hex(0xFFFFFF, alpha: 0.2)
  /// The tag, and hovered (`svg:12-13`).
  static let tagFill = hex(0x8E8E93)
  static let tagHoverFill = hex(0xA1A1A6)
  /// The tag's icon and name; the tick, the "?" and the badge's backing (`svg:1`).
  static let tagInk = hex(0x1C1C1E)
  /// The clicked outline, a clicked tag, the panel's outline (`svg:15`, `svg:344`).
  static let accent = hex(0x0A84FF)
  /// A clicked cell, the panel's band (`svg:344`, `svg:353`).
  static let clickedFill = hex(0x1A3046)
  /// A clicked tag's icon and name (`svg:346`).
  static let clickedInk = hex(0xFFFFFF)
  /// The agent's and the human's words, panel values (`svg:7`).
  static let primaryInk = hex(0xFFFFFF)
  /// Details, panel labels, "of 2", "None" (`svg:8`).
  static let secondaryInk = hex(0xA0A0A0)
  /// Between command rows in a cell (`svg:154`).
  static let rule = hex(0xFFFFFF, alpha: 0.15)
  /// The transcript column's background (`svg:256`).
  static let columnFill = appearance(dark: hex(0x1E1E1E), light: .windowBackgroundColor)
  /// Text drawn straight on `columnFill` (`svg:782`).
  static let onBackgroundPrimary = appearance(dark: hex(0xFFFFFF), light: .labelColor)
  /// Captions and icons drawn straight on `columnFill` (`svg:780`, `svg:784`).
  static let onBackgroundSecondary = appearance(dark: hex(0xA0A0A0), light: .secondaryLabelColor)
  /// Rules drawn straight on `columnFill` (`svg:221`, `svg:778`, `svg:792`).
  static let backgroundRule = appearance(
    dark: hex(0xFFFFFF, alpha: 0.15), light: hex(0x000000, alpha: 0.15))
  /// The waiting mark, the unsandboxed triangle (`svg:64`, `svg:93`).
  static let yellow = hex(0xFFD60A)
  /// A waiting call's outline (`svg:766`).
  static let waitingStroke = hex(0xFFD60A, alpha: 0.6)
  /// The human's bubble (`svg:197`): macs's own, not scopekit's `HumanInputColor` (FXIsoscope's).
  static let humanFill = hex(0x183D62)
  /// The panel's body (`svg:352`).
  static let panelFill = hex(0x24282E)
  /// A command's card, its outline and its head band (`svg:519-520`).
  static let cardFill = hex(0x2A2F37)
  static let cardStroke = hex(0xFFFFFF, alpha: 0.1)
  static let cardHeadFill = hex(0x34404E)
  /// A field (command, stream, comment) and its outline (`svg:17`).
  static let fieldFill = hex(0x18191C)
  static let fieldStroke = hex(0xFFFFFF, alpha: 0.12)
  /// Every scroller the mockup draws (`svg:18`).
  static let scroller = hex(0xFFFFFF, alpha: 0.3)
  /// Selected text in a panel field (`svg:388`).
  static let selection = hex(0x3B5E86)
  /// Deny, Approve for 5 Minutes (`svg:797`).
  static let buttonFill = hex(0x48484A)
  /// Baseline to baseline, every wrapped or listed line (`svg:181-182`).
  nonisolated static let lineSpacing: CGFloat = 18
  /// Cells, bubble, the tag's left corners, cards (`svg:132`).
  static let cellRadius: CGFloat = 10
  /// Fields, buttons (`svg:363`).
  static let fieldRadius: CGFloat = 6
  /// The panel (`svg:352`). Nonisolated: the panel's `Shape` reads it off the main actor.
  nonisolated static let panelRadius: CGFloat = 12
  /// Every outline but the clicked one and the panel's.
  nonisolated static let hairlineWidth: CGFloat = 1
  /// The clicked outline and the panel's outline (`svg:344`).
  nonisolated static let clickedStroke: CGFloat = 1.5

  /// `Color.transcriptHairline`: a divider, a table's row rule.
  static let hairline = dynamic(.labelColor, alpha: TranscriptStyle.hairlineOpacity)
  /// `Color.onHumanInput`: chips and cards drawn on the bubble.
  static let onHumanFill = HumanInputColor.onPlatform
  /// The still running mark's ring and arc (`RunningIndicatorNSView`'s colours).
  static let runningRing = NSColor.quaternaryLabelColor
  static let runningArc = NSColor.secondaryLabelColor
  /// The running mark's side (`RunningIndicatorView`'s default).
  static let runningSize: CGFloat = 10

  // MARK: Text

  /// SwiftUI's line height for a font: its ascender and descender each rounded up (11 pt
  /// system: 14; 13 pt: 16), a point or so more than AppKit's own.
  static func lineHeight(_ font: NSFont) -> CGFloat {
    ceil(font.ascender) + ceil(-font.descender) + ceil(max(font.leading, 0))
  }

  /// The first baseline below a text's top, as `lineHeight` lays it out (AppKit puts a fixed
  /// line height's extra space above the glyphs).
  static func baseline(_ font: NSFont) -> CGFloat {
    lineHeight(font) + font.descender
  }

  /// Text as a row draws it: one font and colour, SwiftUI's line height, wrapping by word
  /// (and by character within a word too long for the line, as SwiftUI does) unless
  /// `lineBreak` says otherwise.
  static func text(
    _ string: String, font: NSFont, color: NSColor,
    lineBreak: NSLineBreakMode = .byWordWrapping, alignment: NSTextAlignment = .natural
  ) -> NSMutableAttributedString {
    NSMutableAttributedString(
      string: string, attributes: attributes(font: font, color: color, lineBreak: lineBreak, alignment: alignment))
  }

  /// The attributes `text` uses, for building a string of several runs.
  static func attributes(
    font: NSFont, color: NSColor, lineBreak: NSLineBreakMode = .byWordWrapping,
    alignment: NSTextAlignment = .natural
  ) -> [NSAttributedString.Key: Any] {
    let paragraph = NSMutableParagraphStyle()
    let height = lineHeight(font)
    paragraph.minimumLineHeight = height
    paragraph.maximumLineHeight = height
    paragraph.lineBreakMode = lineBreak
    paragraph.alignment = alignment
    return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
  }

  /// The size a text takes at most `width` wide, in at most `maxLines` lines (nil: any),
  /// rounded up to whole points. Its width is the widest line's, so a short text is narrow.
  static func measure(_ text: NSAttributedString, width: CGFloat, maxLines: Int? = nil) -> CGSize {
    guard text.length > 0 else { return .zero }
    let bounds = text.boundingRect(
      with: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading])
    var height = ceil(bounds.height)
    if let maxLines, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
      height = min(height, lineHeight(font) * CGFloat(maxLines))
    }
    return CGSize(width: min(ceil(bounds.width), max(width, 1)), height: height)
  }

  /// Text set on `lineSpacing` baselines, 18 apart: a text cell's and the bubble's wrapped
  /// lines (`svg:181-182`, 020349), the body font, wrapping by word.
  static func spacedText(
    _ string: String, color: NSColor, alignment: NSTextAlignment = .natural
  ) -> NSMutableAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineSpacing
    paragraph.maximumLineHeight = lineSpacing
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.alignment = alignment
    return NSMutableAttributedString(
      string: string, attributes: [.font: body, .foregroundColor: color, .paragraphStyle: paragraph])
  }

  /// The top of a `spacedText` rect whose first baseline falls at `baseline`: AppKit puts a
  /// line's extra height above the glyphs, so the baseline sits the descent above its foot.
  static func spacedTop(baseline: CGFloat) -> CGFloat {
    baseline - (lineSpacing + body.descender)
  }

  /// How many lines a `spacedText` takes at `width`; at least one.
  static func spacedLines(_ text: NSAttributedString, width: CGFloat) -> Int {
    max(1, Int((measure(text, width: width).height / lineSpacing).rounded()))
  }

  /// A text cell's height (the agent's text, the bubble): 23 to the first baseline, then 18 a
  /// line, and 15 under the last (`svg:180-182`), so 20 + 18 a line.
  static func textCellHeight(lines: Int) -> CGFloat {
    cellBaseline - lineSpacing + lineSpacing * CGFloat(max(lines, 1)) + 15
  }

  /// A text's one-line width (its ideal width, unwrapped).
  static func idealWidth(_ text: NSAttributedString) -> CGFloat {
    guard text.length > 0 else { return 0 }
    return ceil(
      text.boundingRect(
        with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading]
      ).width)
  }

  /// A long text as items of at most `chunkLines` source lines each, stacked from `origin`,
  /// so a row draws only the chunks a dirty rect touches; returns the items and their
  /// height. Chunks split at newlines, so the wrapping is the whole text's.
  static func textItems(
    _ string: String, font: NSFont, color: NSColor, origin: CGPoint, width: CGFloat,
    chunkLines: Int = 64
  ) -> (items: [StaticPaintedRow.Item], height: CGFloat) {
    var items: [StaticPaintedRow.Item] = []
    var y = origin.y
    let lines = string.split(separator: "\n", omittingEmptySubsequences: false)
    var start = 0
    while start < lines.count {
      let end = min(start + chunkLines, lines.count)
      let chunk = lines[start..<end].joined(separator: "\n")
      let attributed = text(chunk.isEmpty ? " " : chunk, font: font, color: color)
      // An empty line is a line's height, as it is in the whole text.
      let height: CGFloat
      if chunk.isEmpty {
        height = lineHeight(font)
      } else if end - start == chunkLines {
        // A full chunk doesn't change as output streams in: measure it once per width.
        let key = ChunkKey(text: chunk, font: font.fontName, size: font.pointSize, width: width)
        if let known = chunkHeights[key] {
          height = known
        } else {
          height = measure(attributed, width: width).height
          if chunkHeights.count >= chunkCacheLimit { chunkHeights.removeAll(keepingCapacity: true) }
          chunkHeights[key] = height
        }
      } else {
        height = measure(attributed, width: width).height
      }
      items.append(.text(attributed, CGRect(x: origin.x, y: y, width: width, height: height)))
      y += height
      start = end
    }
    return (items, y - origin.y)
  }

  /// The heights of full chunks already measured, by text, font and width, so a row
  /// rebuilt as its output grows (a new instance each time) measures only its last,
  /// still-growing chunk. Cleared whole when it fills.
  private struct ChunkKey: Hashable {
    var text: String
    var font: String
    var size: CGFloat
    var width: CGFloat
  }
  private static var chunkHeights: [ChunkKey: CGFloat] = [:]
  private static let chunkCacheLimit = 2048

  // MARK: Symbols

  /// An SF Symbol's size at a point size and weight (SwiftUI's `Image(systemName:)` in that
  /// font draws it the same size).
  static func symbolSize(_ symbol: StaticSymbol) -> CGSize {
    symbol.image?.size ?? CGSize(width: symbol.pointSize, height: symbol.pointSize)
  }

  /// The frame for a symbol centred on a line box (SwiftUI's `Label` centres its icon on the
  /// title's line; a baseline-aligned symbol sits almost the same).
  static func symbolFrame(_ symbol: StaticSymbol, x: CGFloat, lineTop: CGFloat, lineHeight: CGFloat) -> CGRect {
    let size = symbolSize(symbol)
    return CGRect(x: x, y: lineTop + (lineHeight - size.height) / 2, width: size.width, height: size.height)
  }
}

/// An SF Symbol to draw: its name, size, weight and colour (resolved as it draws).
struct StaticSymbol {
  var name: String
  var pointSize: CGFloat
  var weight: NSFont.Weight = .regular
  var color: NSColor

  /// The configured image, cached by name, size and weight.
  @MainActor var image: NSImage? {
    let key = "\(name)|\(pointSize)|\(weight.rawValue)"
    if let cached = StaticSymbolCache.images[key] { return cached }
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    StaticSymbolCache.images[key] = image
    return image
  }

  /// Draws it tinted in `rect` (in a flipped view).
  @MainActor func draw(in rect: CGRect) {
    guard let image else { return }
    let color = color
    let tinted = NSImage(size: image.size, flipped: false) { bounds in
      // The symbol's shape, in the colour alone (a translucent colour stays translucent).
      image.draw(in: bounds)
      color.set()
      bounds.fill(using: .sourceIn)
      return true
    }
    tinted.draw(
      in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
}

@MainActor
private enum StaticSymbolCache {
  static var images: [String: NSImage?] = [:]
}

/// A row drawn from a list of items, laid out by a closure for each width: what most of the
/// transcript's quiet rows are (text, an icon, a fill, a hairline). One view, one layer, no
/// subviews; rendered once into its layer (`StaticRowImage`) until its layout, scale or
/// appearance changes.
@MainActor
final class StaticPaintedRow: NSView, StaticSelectableRow {
  /// One thing it draws, in its own (flipped) coordinates.
  enum Item {
    /// Text drawn from the rect's top left, wrapping in its width, cut to its height (the
    /// last line visible truncated, by the paragraph's line break mode).
    case text(NSAttributedString, CGRect)
    case symbol(StaticSymbol, CGRect)
    /// A drawn icon or mark (`TranscriptGlyph`), an icon in the colour given.
    case glyph(TranscriptGlyph, CGRect, NSColor)
    /// A fill, its corners rounded by the radius (0: square).
    case fill(NSColor, CGRect, radius: CGFloat)
    /// An outline of the given width, drawn inside the rect, its corners rounded by the radius.
    case stroke(NSColor, CGRect, radius: CGFloat, width: CGFloat)
    /// The running mark, still: a faint ring and a short arc.
    case runningMark(CGRect)
  }

  /// The layout: the row's height and its items at a width.
  typealias Layout = @MainActor (CGFloat) -> (height: CGFloat, items: [Item])

  private let layoutItems: Layout
  private var items: [Item] = []
  let image = StaticRowImage()
  /// The spinner (`svg:77-86`) lives on a layer of its own over the row's bitmap, so its
  /// turning never draws the row again (140642). The layer holds the spinner at rest; a
  /// keyframe animation turns it an eighth of a turn at a time, eight steps a second, and
  /// Core Animation runs it off the main thread. While the Mac's Reduce Motion is on it
  /// still turns, slowly (020349, the human's word of 2026-12-29): a call that is working
  /// must still look so.
  private var spinnerLayer: CALayer?
  private var spinnerPaintKey: String?
  /// Whether it listens for Reduce Motion changing: while it draws a spinner in a window.
  private var watchesMotion = false
  nonisolated static let spinnerStepsPerTurn = 8
  /// One turn takes this long, so each step lasts an eighth of it.
  nonisolated static let spinnerTurnDuration: TimeInterval = 1
  /// One turn under Reduce Motion: a step every half second.
  nonisolated static let spinnerSlowTurnDuration: TimeInterval = 4
  private nonisolated static let spinnerAnimationKey = "spinner"
  /// Whether the Mac's Reduce Motion is on (a seam for the tests).
  var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  init(layout: @escaping Layout) {
    layoutItems = layout
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
  }

  required init?(coder: NSCoder) { nil }

  // Nonisolated: AppKit asks it of every view on each walk, and a main-actor getter checks
  // the executor each time. (`isOpaque` is NSView's own `false`, so not overridden.)
  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func layout(forWidth width: CGFloat) -> CGFloat {
    let laid = layoutItems(width)
    items = laid.items
    let height = ceil(laid.height)
    setFrameSize(NSSize(width: width, height: height))
    image.invalidate()
    needsDisplay = true
    updateSpinner()
    return height
  }

  /// Whether it draws a spinner at its last layout.
  var drawsSpinner: Bool {
    items.contains { if case .glyph(.spinner, _, _) = $0 { true } else { false } }
  }

  /// Whether the spinner's layer is turning (for the tests).
  var spinnerTurns: Bool {
    spinnerLayer?.animation(forKey: Self.spinnerAnimationKey) != nil
  }

  /// How long one turn of the spinner's animation takes (for the tests).
  var spinnerTurnSeconds: TimeInterval? {
    spinnerLayer?.animation(forKey: Self.spinnerAnimationKey)?.duration
  }

  /// The angles the spinner's animation steps through, in radians (for the tests).
  var spinnerAngles: [Double] {
    let turn = spinnerLayer?.animation(forKey: Self.spinnerAnimationKey) as? CAKeyframeAnimation
    return (turn?.values as? [NSNumber])?.map(\.doubleValue) ?? []
  }

  /// The spinner's layer, when the row has one (for the tests).
  var spinnerLayerFrame: CGRect? { spinnerLayer?.frame }

  /// The spinner's frame and color at the last layout.
  private var spinnerSpec: (rect: CGRect, color: NSColor)? {
    for item in items {
      if case .glyph(.spinner, let rect, let color) = item { return (rect, color) }
    }
    return nil
  }

  /// Puts the spinner on its own layer over the row and turns it: at one turn a second, or
  /// slowly while Reduce Motion is on. While a spinner shows in a window, it listens for
  /// Reduce Motion changing.
  func updateSpinner() {
    let shows = window != nil && drawsSpinner
    let center = NSWorkspace.shared.notificationCenter
    if shows, !watchesMotion {
      center.addObserver(
        self, selector: #selector(motionSettingChanged),
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
      watchesMotion = true
    } else if !shows, watchesMotion {
      center.removeObserver(
        self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
      watchesMotion = false
    }
    guard let spec = spinnerSpec, let host = layer else {
      spinnerLayer?.removeFromSuperlayer()
      spinnerLayer = nil
      return
    }
    let spin = spinnerLayer ?? CALayer()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if spin.superlayer !== host { host.addSublayer(spin) }
    spinnerLayer = spin
    spin.frame = spec.rect
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    spin.contentsScale = scale
    let size = spec.rect.size
    // Drawn again only when its size, color, scale or appearance changed (layout runs on every resize).
    let paintKey = "\(size.width)x\(size.height)@\(scale) \(spec.color) \(effectiveAppearance.name.rawValue)"
    if paintKey != spinnerPaintKey || spin.contents == nil {
      spinnerPaintKey = paintKey
      let picture = NSImage(size: size, flipped: true) { bounds in
        TranscriptGlyph.spinner(step: 0).draw(in: bounds, color: spec.color)
        return true
      }
      effectiveAppearance.performAsCurrentDrawingAppearance {
        spin.contents = picture.layerContents(forContentsScale: scale)
      }
    }
    CATransaction.commit()
    let duration = reducesMotion() ? Self.spinnerSlowTurnDuration : Self.spinnerTurnDuration
    if spin.animation(forKey: Self.spinnerAnimationKey)?.duration != duration {
      // Discrete keyframes: the spokes jump an eighth of a turn at a time, never glide.
      // Always clockwise: the row is flipped (`isFlipped` is fixed), the layer is placed by its
      // flipped frame, and a positive angle turns clockwise in a flipped tree.
      let sign = 1.0
      let steps = Self.spinnerStepsPerTurn
      let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
      turn.values = (0..<steps).map { NSNumber(value: sign * Double($0) * 2 * .pi / Double(steps)) }
      turn.calculationMode = .discrete
      turn.duration = duration
      turn.repeatCount = .infinity
      turn.isRemovedOnCompletion = false
      spin.add(turn, forKey: Self.spinnerAnimationKey)
    }
  }

  @objc private func motionSettingChanged(_ note: Notification) { updateSpinner() }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
    updateSpinner()
  }

  /// The texts it draws at its last layout, in order (for the tests).
  var drawnStrings: [String] {
    items.compactMap { if case .text(let text, _) = $0 { text.string } else { nil } }
  }

  /// The texts it draws, with their attributes (for the tests).
  var drawnTexts: [NSAttributedString] {
    items.compactMap { if case .text(let text, _) = $0 { text } else { nil } }
  }

  /// The texts it draws, with their rects (for the tests).
  var drawnTextFrames: [(text: NSAttributedString, frame: CGRect)] {
    items.compactMap { if case .text(let text, let rect) = $0 { (text, rect) } else { nil } }
  }

  /// The fills and outlines it draws at its last layout, in order (for the tests).
  var drawnFills: [(color: NSColor, frame: CGRect)] {
    items.compactMap { if case .fill(let color, let rect, _) = $0 { (color, rect) } else { nil } }
  }

  var drawnStrokes: [(color: NSColor, frame: CGRect)] {
    items.compactMap { if case .stroke(let color, let rect, _, _) = $0 { (color, rect) } else { nil } }
  }

  /// The outlines with their widths (for the tests).
  var drawnOutlineWidths: [CGFloat] {
    items.compactMap { if case .stroke(_, _, _, let width) = $0 { width } else { nil } }
  }

  /// The glyphs it draws at its last layout, in order, with their frames (for the tests).
  var drawnGlyphs: [(glyph: TranscriptGlyph, frame: CGRect, color: NSColor)] {
    items.compactMap { if case .glyph(let glyph, let rect, let color) = $0 { (glyph, rect, color) } else { nil } }
  }

  /// The symbols it draws at its last layout, in order, with their frames (for the tests).
  var drawnSymbols: [(name: String, frame: CGRect)] {
    items.compactMap { if case .symbol(let symbol, let rect) = $0 { (symbol.name, rect) } else { nil } }
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    needsDisplay = true
    updateSpinner()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { image.park(self) } else { image.unpark() }
    updateSpinner()
  }

  override var wantsUpdateLayer: Bool { StaticRowImage.fits(self) }

  override func updateLayer() {
    image.update(self) { [bounds] in drawItems(in: bounds) }
  }

  /// Only for a row too big for one bitmap.
  override func draw(_ dirtyRect: NSRect) {
    StaticRowDraws.record(self)
    drawItems(in: dirtyRect)
  }

  private func drawItems(in dirtyRect: NSRect) {
    for item in items {
      switch item {
      case .text(let text, let rect):
        guard rect.intersects(dirtyRect) else { continue }
        text.draw(
          with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
          context: nil)
      case .symbol(let symbol, let rect):
        guard rect.intersects(dirtyRect) else { continue }
        symbol.draw(in: rect)
      case .glyph(let glyph, let rect, let color):
        guard rect.intersects(dirtyRect) else { continue }
        // The spinner is on its own layer (`updateSpinner`), never in the row's bitmap.
        if case .spinner = glyph { continue }
        glyph.draw(in: rect, color: color)
      case .fill(let color, let rect, let radius):
        guard rect.intersects(dirtyRect) else { continue }
        color.setFill()
        if radius > 0 {
          NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        } else {
          rect.fill(using: .sourceOver)
        }
      case .stroke(let color, let rect, let radius, let width):
        guard rect.intersects(dirtyRect) else { continue }
        color.setStroke()
        let inset = rect.insetBy(dx: width / 2, dy: width / 2)
        let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
        path.lineWidth = width
        path.stroke()
      case .runningMark(let rect):
        guard rect.intersects(dirtyRect) else { continue }
        Self.drawRunningMark(in: rect)
      }
    }
  }

  /// Its text items in order, for a selection: an item below the one before starts a new
  /// line, one beside it follows a space.
  var selectionPieces: [StaticTextPiece] {
    var pieces: [StaticTextPiece] = []
    for item in items {
      guard case .text(let text, let rect) = item else { continue }
      let below = pieces.last.map { rect.minY >= $0.rect.maxY - 0.5 } ?? true
      pieces.append(StaticTextPiece(text, rect, joiner: below ? .newline : .space))
    }
    return pieces
  }

  /// `RunningIndicatorLayer` at rest: the ring, and the arc from three o'clock a fifth of a
  /// turn clockwise.
  private static func drawRunningMark(in rect: CGRect) {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = max(min(rect.width, rect.height) / 2 - 1, 0)
    let ring = NSBezierPath()
    ring.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
    ring.lineWidth = 1.5
    StaticTranscriptStyle.runningRing.setStroke()
    ring.stroke()
    // Flipped: increasing angles turn clockwise on screen.
    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 72, clockwise: false)
    arc.lineWidth = 1.5
    arc.lineCapStyle = .round
    StaticTranscriptStyle.runningArc.setStroke()
    arc.stroke()
  }
}
