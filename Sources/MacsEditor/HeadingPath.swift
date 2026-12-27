import AppKit
import Foundation
import Observation

// The heading path (macs-7): a bar over the top of a Markdown viewer or editor naming the
// headings the top line sits under (`Plan › Steps › macs`), updated as the text scrolls;
// a click on a level goes to that heading.
//
// - **No heading, no bar;** and none until the text is scrolled, so a short document that
//   fits shows none, and none above the first heading.
// - **It floats over the text** (no layout shift), on the bar material.
// - The viewer takes its headings from its own blocks; the editor from `MarkdownHeadings`
//   (ATX and setext headings; code fences and front matter are not headings).

/// One heading of a document: `key` places it (the viewer's block index, the editor's
/// UTF-16 offset of its line), in document order.
package struct HeadingPathHeading: Equatable, Sendable {
  package let key: Int
  package let level: Int
  package let title: String

  package init(key: Int, level: Int, title: String) {
    self.key = key
    self.level = level
    self.title = title
  }
}

/// One level of the bar: the heading's place in the document's list of headings.
package struct HeadingPathItem: Equatable, Sendable {
  package let ordinal: Int
  package let level: Int
  package let title: String
}

package enum HeadingPath {
  /// The bar's height; a heading counts as passed once its top is under the bar.
  package static let barHeight: CGFloat = 26

  /// The headings over heading `current` and it: the last heading above it at each
  /// shallower level, outermost first. A heading closes every heading at its level or
  /// deeper.
  package static func path(levels: [Int], through current: Int) -> [Int] {
    guard current >= 0, current < levels.count else { return [] }
    var stack: [Int] = []
    for index in 0...current {
      while let last = stack.last, levels[last] >= levels[index] { stack.removeLast() }
      stack.append(index)
    }
    return stack
  }

  /// The last heading whose key is at most `key`: the one the place sits under.
  package static func current(in headings: [HeadingPathHeading], at key: Int) -> Int? {
    var low = 0
    var high = headings.count
    while low < high {
      let mid = (low + high) / 2
      if headings[mid].key <= key { low = mid + 1 } else { high = mid }
    }
    return low == 0 ? nil : low - 1
  }
}

/// What the bar shows: set by its view (the viewer's or the editor's) as the text
/// scrolls; only `path` is observed, and it is set only when it changes.
@MainActor
@Observable
package final class HeadingPathModel {
  package init() {}

  /// The levels shown, outermost first; empty hides the bar.
  package private(set) var path: [HeadingPathItem] = []

  @ObservationIgnored package private(set) var headings: [HeadingPathHeading] = []
  /// The viewer's: each heading block's top, under the bar's top edge, by its key.
  @ObservationIgnored private var tops: [Int: CGFloat] = [:]
  @ObservationIgnored private var scrolled = false
  @ObservationIgnored private var pending = false

  /// The document's headings, after a load or an edit; the caller then shows the path
  /// (`show`, or the viewer's `refreshFromTops`).
  package func set(headings: [HeadingPathHeading]) {
    guard headings != self.headings else { return }
    self.headings = headings
    if headings.isEmpty { tops = [:] }
  }

  /// Shows the path through heading `current` (nil: above the first), or none while
  /// the text isn't scrolled.
  package func show(through current: Int?, scrolled: Bool) {
    let levels = headings.map(\.level)
    let ordinals = scrolled ? current.map { HeadingPath.path(levels: levels, through: $0) } ?? [] : []
    let items = ordinals.map {
      HeadingPathItem(ordinal: $0, level: headings[$0].level, title: headings[$0].title)
    }
    if items != path { path = items }
  }

  // MARK: The viewer's: the headings' tops as they move

  /// A heading block's top moved (in the scroll view's space).
  package func setTop(_ top: CGFloat, of key: Int) {
    guard tops[key] != top else { return }
    tops[key] = top
    refreshSoon()
  }

  /// Whether the page is scrolled from its top.
  package func setScrolled(_ scrolled: Bool) {
    guard self.scrolled != scrolled else { return }
    self.scrolled = scrolled
    refreshSoon()
  }

  /// One update for a frame's many moves.
  private func refreshSoon() {
    guard !pending else { return }
    pending = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.refreshFromTops() }
    }
  }

  /// The path from the tops: the last heading whose top has reached the bar.
  package func refreshFromTops() {
    pending = false
    var current: Int?
    for (index, heading) in headings.enumerated() {
      guard let top = tops[heading.key] else { continue }
      if top <= HeadingPath.barHeight + 1 { current = index } else { break }
    }
    show(through: current, scrolled: scrolled)
  }
}

/// The bar: each level a button, `›` between them, the innermost the brightest. AppKit
/// (macs-5): it observes `model`, rebuilds its levels when the path changes, and hides
/// itself while the path is empty; its owner lays it over the top of the text,
/// `HeadingPath.barHeight` high.
@MainActor
package final class HeadingPathBarView: NSVisualEffectView {
  private let model: HeadingPathModel
  private let go: @MainActor (Int) -> Void
  private let row = NSStackView()
  private let line = NSBox()
  private var shown: [HeadingPathItem]?
  private var isTornDown = false

  package init(model: HeadingPathModel, go: @escaping @MainActor (Int) -> Void) {
    self.model = model
    self.go = go
    super.init(frame: .zero)
    material = .headerView
    blendingMode = .withinWindow
    state = .followsWindowActiveState
    row.orientation = .horizontal
    row.spacing = 5
    row.alignment = .centerY
    row.translatesAutoresizingMaskIntoConstraints = false
    line.boxType = .separator
    line.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    addSubview(line)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
      line.leadingAnchor.constraint(equalTo: leadingAnchor),
      line.trailingAnchor.constraint(equalTo: trailingAnchor),
      line.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Heading path")
    isHidden = true
    editorObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Stops its observing: its owner is going.
  package func tearDown() { isTornDown = true }

  private func apply() {
    let path = model.path
    guard path != shown else { return }
    shown = path
    isHidden = path.isEmpty
    for view in row.arrangedSubviews { view.removeFromSuperview() }
    let font = NSFont.preferredFont(forTextStyle: .callout)
    for (position, item) in path.enumerated() {
      if position > 0 {
        let chevron = NSImageView(
          image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
            ?? NSImage())
        chevron.symbolConfiguration = .init(textStyle: .caption2)
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.setAccessibilityElement(false)
        row.addArrangedSubview(chevron)
      }
      let ordinal = item.ordinal
      let button = HeadingPathLevel(title: item.title, font: font) { [weak self] in
        self?.go(ordinal)
      }
      button.contentTintColor =
        position == path.count - 1 ? .labelColor : .secondaryLabelColor
      row.addArrangedSubview(button)
    }
  }
}

/// One level of the heading path: a plain, one-line button that truncates its tail.
@MainActor
private final class HeadingPathLevel: NSButton {
  private let onPress: () -> Void

  init(title: String, font: NSFont, onPress: @escaping () -> Void) {
    self.onPress = onPress
    super.init(frame: .zero)
    self.title = title
    self.font = font
    isBordered = false
    bezelStyle = .regularSquare
    lineBreakMode = .byTruncatingTail
    toolTip = "Go to this heading"
    target = self
    action = #selector(press)
    setContentCompressionResistancePriority(.init(250), for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var contentTintColor: NSColor? {
    didSet {
      let paragraph = NSMutableParagraphStyle()
      paragraph.lineBreakMode = .byTruncatingTail
      attributedTitle = NSAttributedString(
        string: title,
        attributes: [
          .font: font ?? NSFont.systemFont(ofSize: 0),
          .foregroundColor: contentTintColor ?? NSColor.labelColor,
          .paragraphStyle: paragraph,
        ])
    }
  }

  @objc private func press() { onPress() }
}

/// A Markdown file's headings, read from its text (the editor's): ATX (`## Title`) and
/// setext (a line underlined with `===` or `---`). Lines in code fences and a YAML front
/// matter block at the top are not headings; neither is an indented (code) line, a line
/// in a list or a quote (up to the next blank line), nor a heading with no title.
package enum MarkdownHeadings {
  package static func headings(in text: NSString) -> [HeadingPathHeading] {
    var lines: [(offset: Int, text: String)] = []
    var location = 0
    while location < text.length {
      var start = 0
      var end = 0
      var contentsEnd = 0
      text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
      lines.append((start, text.substring(with: NSRange(location: start, length: contentsEnd - start))))
      location = max(end, location + 1)
    }
    var found: [HeadingPathHeading] = []
    var index = frontMatterEnd(lines)
    var fence: (mark: Character, count: Int)?
    // The line before, while it could be a setext heading's title.
    var paragraph: (offset: Int, text: String)?
    // In a list or a quote, until a blank line: its lines (lazy continuations among
    // them) are never a setext heading's title.
    var inBlock = false
    while index < lines.count {
      let line = lines[index]
      index += 1
      let (indent, body) = split(line.text)
      if let open = fence {
        if indent < 4, let close = fenceRun(body), close.mark == open.mark, close.count >= open.count,
          body.dropFirst(close.count).allSatisfy(\.isWhitespace)
        {
          fence = nil
        }
        continue
      }
      if indent < 4, let run = fenceRun(body), run.mark == "~" || !body.dropFirst(run.count).contains("`") {
        fence = run
        paragraph = nil
        continue
      }
      if body.isEmpty {
        paragraph = nil
        inBlock = false
        continue
      }
      if indent >= 4 && paragraph == nil {
        continue
      }
      if indent < 4, isBlockStart(body) {
        inBlock = true
        paragraph = nil
        continue
      }
      if indent < 4, let atx = atx(body) {
        if !atx.title.isEmpty {
          found.append(HeadingPathHeading(key: line.offset, level: atx.level, title: atx.title))
        }
        paragraph = nil
        inBlock = false
        continue
      }
      if indent < 4, let level = underline(body), let title = paragraph {
        let words = clean(title.text)
        if !words.isEmpty {
          found.append(HeadingPathHeading(key: title.offset, level: level, title: words))
        }
        paragraph = nil
        continue
      }
      paragraph = !inBlock && indent < 4 && isParagraph(body) ? line : nil
    }
    return found
  }

  /// The index of the first line after a front matter block (`---` … `---` or `...`)
  /// that opens the file; 0 when there's none, or it never closes.
  private static func frontMatterEnd(_ lines: [(offset: Int, text: String)]) -> Int {
    guard lines.first?.text.trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
    for index in 1..<max(1, lines.count) {
      let line = lines[index].text.trimmingCharacters(in: .whitespaces)
      if line == "---" || line == "..." { return index + 1 }
    }
    return 0
  }

  /// The line's indent (a tab to the next 4-column stop) and the rest, its trailing
  /// whitespace dropped.
  private static func split(_ line: String) -> (Int, Substring) {
    var indent = 0
    var rest = Substring(line)
    while let first = rest.first, first == " " || first == "\t" {
      indent = first == "\t" ? (indent / 4 + 1) * 4 : indent + 1
      rest = rest.dropFirst()
    }
    while let last = rest.last, last.isWhitespace { rest = rest.dropLast() }
    return (indent, rest)
  }

  /// A fence's mark and length: three or more backticks or tildes.
  private static func fenceRun(_ body: Substring) -> (mark: Character, count: Int)? {
    guard let mark = body.first, mark == "`" || mark == "~" else { return nil }
    let count = body.prefix { $0 == mark }.count
    return count >= 3 ? (mark, count) : nil
  }

  private static func atx(_ body: Substring) -> (level: Int, title: String)? {
    let level = body.prefix { $0 == "#" }.count
    guard (1...6).contains(level) else { return nil }
    var rest = body.dropFirst(level)
    guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
    rest = rest.drop { $0 == " " || $0 == "\t" }
    // A closing run of `#`s, after a space (or the whole title), isn't the title's.
    let closing = rest.reversed().prefix { $0 == "#" }.count
    if closing > 0 {
      let before = rest.dropLast(closing)
      if before.isEmpty || before.last == " " || before.last == "\t" { rest = before }
    }
    return (level, clean(String(rest)))
  }

  /// `===` makes the line above a level-1 heading, `---` a level-2 one.
  private static func underline(_ body: Substring) -> Int? {
    guard let mark = body.first, mark == "=" || mark == "-", body.allSatisfy({ $0 == mark }) else {
      return nil
    }
    return mark == "=" ? 1 : 2
  }

  /// Whether a line opens a list item or a quote (`- `, `* `, `+ `, `1. `, `1) `, `>`).
  private static func isBlockStart(_ body: Substring) -> Bool {
    guard let first = body.first else { return false }
    if first == ">" { return true }
    if "-*+".contains(first), body.count == 1 || body.dropFirst().first == " " || body.dropFirst().first == "\t" {
      // `- - -` and `* * *` are thematic breaks, not items.
      return !body.allSatisfy { $0 == first || $0 == " " || $0 == "\t" } || body.count == 1
    }
    let digits = body.prefix(while: \.isNumber)
    if !digits.isEmpty, digits.count <= 9, let after = body.dropFirst(digits.count).first, after == "." || after == ")" {
      let next = body.dropFirst(digits.count + 1).first
      return next == nil || next == " " || next == "\t"
    }
    return false
  }

  /// Whether a line could be a paragraph's (so a setext title): not a table's row or
  /// rule, nor a thematic break.
  private static func isParagraph(_ body: Substring) -> Bool {
    guard let first = body.first, first != "|" else { return false }
    if "-*_".contains(first), body.allSatisfy({ $0 == first || $0 == " " || $0 == "\t" }) { return false }
    return underline(body) == nil
  }

  /// A heading's text as shown: its code marks and emphasis stars dropped, and a
  /// link's text kept without its address.
  static func clean(_ title: String) -> String {
    var text = title.trimmingCharacters(in: .whitespaces)
    // `[words](address)` → `words`.
    var from = text.startIndex
    while let open = text.range(of: "](", range: from..<text.endIndex) {
      guard let close = text[open.upperBound...].firstIndex(of: ")"),
        let start = text[from..<open.lowerBound].lastIndex(of: "[")
      else {
        from = open.upperBound
        continue
      }
      let words = String(text[text.index(after: start)..<open.lowerBound])
      text.replaceSubrange(start...close, with: words)
      from = text.index(start, offsetBy: words.count)
    }
    text = text.replacingOccurrences(of: "`", with: "")
    text = text.replacingOccurrences(of: "**", with: "")
    return text
  }
}
