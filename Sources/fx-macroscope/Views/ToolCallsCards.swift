import AppKit
import SwiftUI

/// One thing the panel draws, where it goes (item 020349, F2), in the content's coordinates:
/// x from the panel's left edge, y down from the band's bottom.
struct ToolCallsItem: Equatable {
  enum Kind: Equatable {
    /// A label in bold `secondaryInk`.
    case label(String)
    /// A value's line in `primaryInk`.
    case value(String)
    /// "None", in `secondaryInk`.
    case none
    /// A result's mark.
    case mark(TranscriptGlyph)
    /// A field and its lines.
    case field([String])
    /// A command's card, its head reading `Command index of count`.
    case card(index: Int, count: Int)
  }

  var kind: Kind
  /// Text: its baseline's start (`origin`, width and height zero). A mark, field or card: its
  /// rect.
  var frame: CGRect
}

/// Where each part of the panel goes (item 020349, F2; the design's "Package F2" table).
/// Main actor: it measures in the transcript style's type.
@MainActor
enum ToolCallsLayout {
  private typealias M = ToolCallsMetrics

  /// The parts placed at `width`, and the content's height. With `room` (the panel's height
  /// under the band), the streams grow to fill it and no further: each fits its lines while
  /// it can, those that overflow share what is left equally, in whole lines, never under three.
  static func lay(
    _ parts: [ToolCallsPart], width: CGFloat, room: CGFloat? = nil,
    wrap: @MainActor (String, CGFloat) -> [String] = ToolCallsMetrics.wrap
  ) -> (items: [ToolCallsItem], height: CGFloat) {
    let natural = place(parts, width: width, streams: [:], wrap: wrap)
    guard let room, natural.height > room, !natural.streams.isEmpty else {
      return (natural.items, natural.height)
    }
    let heights = share(natural.streams, room: room - (natural.height - natural.streams.reduce(0) { $0 + $1.height }))
    let grown = place(parts, width: width, streams: heights, wrap: wrap)
    return (grown.items, grown.height)
  }

  /// A stream's place in the parts (its index at the top level) and its natural height.
  struct Stream: Equatable {
    var index: Int
    var height: CGFloat
  }

  /// Shares `room` among the streams: the shortest first, each its natural height while that
  /// is under an equal share of what is left; the rest an equal share, in whole lines.
  static func share(_ streams: [Stream], room: CGFloat) -> [Int: CGFloat] {
    var heights: [Int: CGFloat] = [:]
    var left = room
    let sorted = streams.sorted(by: { $0.height < $1.height })
    for (done, stream) in sorted.enumerated() {
      let fair = left / CGFloat(sorted.count - done)
      guard stream.height <= fair else {
        // This one and every taller one overflow: they all get the same share, worked out
        // once, so a rounding remainder never makes the last one taller.
        let share = M.wholeLines(fair, minLines: M.streamMinLines)
        for rest in sorted[done...] { heights[rest.index] = min(rest.height, share) }
        return heights
      }
      heights[stream.index] = stream.height
      left -= stream.height
    }
    return heights
  }

  private static func place(
    _ parts: [ToolCallsPart], width: CGFloat, streams: [Int: CGFloat],
    wrap: @MainActor (String, CGFloat) -> [String]
  ) -> (items: [ToolCallsItem], height: CGFloat, streams: [Stream]) {
    var items: [ToolCallsItem] = []
    var found: [Stream] = []
    var next = M.firstLabel
    var end: CGFloat = 0
    let x = M.inset
    let inner = width - 2 * M.inset
    for (index, part) in parts.enumerated() {
      if case .cards(let cards) = part {
        var top = index == 0 ? M.cardGap : next - M.afterCards + M.cardGap
        let cardX = M.cardInset
        let cardWidth = width - 2 * M.cardInset
        for (number, card) in cards.enumerated() {
          let inside = place(
            card, x: cardX + M.cardTextX, width: cardWidth - 2 * M.cardTextX,
            first: top + M.cardHead + M.cardFirstLabel, streams: [:], wrap: wrap)
          let bottom = inside.last + M.cardBottom
          items.append(
            ToolCallsItem(
              kind: .card(index: number + 1, count: cards.count),
              frame: CGRect(x: cardX, y: top, width: cardWidth, height: bottom - top)))
          items += inside.items
          top = bottom + M.cardGap
        }
        end = top
        next = top - M.cardGap + M.afterCards
        continue
      }
      let placed = place(
        [part], x: x, width: inner, first: next, streams: streams[index].map { [0: $0] } ?? [:], wrap: wrap)
      items += placed.items
      if case .stream(_, let lines) = part { found.append(Stream(index: index, height: M.fieldHeight(lines: lines.count))) }
      end = placed.last + M.bottom
      next = placed.next
    }
    return (items, end, found)
  }

  /// Places parts in one column from x `x`, the first label's baseline at `first`: the
  /// items, the last baseline (or a field's bottom less the gap to a label), and the next
  /// label's baseline.
  private static func place(
    _ parts: [ToolCallsPart], x: CGFloat, width: CGFloat, first: CGFloat, streams: [Int: CGFloat],
    wrap: @MainActor (String, CGFloat) -> [String]
  ) -> (items: [ToolCallsItem], last: CGFloat, next: CGFloat) {
    var items: [ToolCallsItem] = []
    var next = first
    var last = first
    func text(_ kind: ToolCallsItem.Kind, _ baseline: CGFloat) {
      items.append(ToolCallsItem(kind: kind, frame: CGRect(x: x, y: baseline, width: 0, height: 0)))
    }
    for (index, part) in parts.enumerated() {
      switch part {
      case .value(let label, let lines):
        text(.label(label), next)
        var baseline = next + M.labelToValue
        for line in lines.flatMap({ wrap($0, width) }) {
          text(.value(line), baseline)
          last = baseline
          baseline += M.line
        }
        next = last + M.toNextLabel
      case .none(let label):
        text(.label(label), next)
        text(.none, next + M.labelToValue)
        last = next + M.labelToValue
        next = last + M.toNextLabel
      case .field(let label, let lines), .stream(let label, let lines):
        text(.label(label), next)
        let top = next + M.labelToField
        let height = streams[index] ?? M.fieldHeight(lines: lines.count)
        items.append(ToolCallsItem(kind: .field(lines), frame: CGRect(x: x, y: top, width: width, height: height)))
        // The foot sits 28 below a last baseline; a field's bottom stands for one 16 above.
        last = top + height - (M.bottom - M.fieldPadding)
        next = top + height + M.toNextLabel
      case .result(let word, let mark, let exitCode):
        text(.label(word), next)
        if let mark {
          let side = TranscriptGlyph.side
          items.append(
            ToolCallsItem(
              kind: .mark(mark),
              frame: CGRect(x: x + M.boldWidth(word) + M.markGap, y: next - M.markRise, width: side, height: side)))
        }
        last = next
        if let exitCode {
          last = next + M.resultToExitCode
          text(.value("Exit code \(exitCode)"), last)
        }
        next = last + M.toNextLabel
      case .cards:
        // Cards hold fields, never cards.
        continue
      }
    }
    return (items, last, next)
  }
}

/// The panel's content (item 020349, F2): the parts, placed by `ToolCallsLayout` at the
/// panel's width, the streams grown to its height; it scrolls when the cards run past it.
/// Package F1 puts it in the panel's body, under the band.
struct ToolCallsContentView: View {
  let parts: [ToolCallsPart]
  /// The panel follows the latest call: its fields show from their ends (macs-2).
  var follow = false
  /// Where the content is scrolled to: its offset, its height and the room shown.
  @State private var scrolled = Scrolled()

  struct Scrolled: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
    var shown: CGFloat = 0
  }

  var body: some View {
    GeometryReader { geometry in
      let laid = ToolCallsLayout.lay(parts, width: geometry.size.width, room: geometry.size.height)
      ScrollView(.vertical) {
        ZStack(alignment: .topLeading) {
          Color.clear.frame(width: geometry.size.width, height: laid.height)
          ForEach(Array(laid.items.enumerated()), id: \.offset) { _, item in
            ToolCallsItemView(item: item, follow: follow)
          }
        }
      }
      .scrollIndicators(.never)
      .onScrollGeometryChange(for: Scrolled.self) { scroll in
        Scrolled(offset: scroll.contentOffset.y, content: scroll.contentSize.height, shown: scroll.containerSize.height)
      } action: { _, now in
        scrolled = now
      }
      .overlay(alignment: .topLeading) {
        if let knob = Self.knob(scrolled, width: geometry.size.width) {
          RoundedRectangle(cornerRadius: ToolCallsMetrics.scroller / 2)
            .fill(Color(nsColor: StaticTranscriptStyle.scroller))
            .frame(width: knob.width, height: knob.height)
            .offset(x: knob.minX, y: knob.minY)
            .allowsHitTesting(false)
        }
      }
    }
  }

  /// The panel's own scroller (`svg:585`), when the content runs past it: 3 wide, its left
  /// edge 6 in from the panel's right, on a track from 6 below the band to 6 above the
  /// bottom.
  static func knob(_ scrolled: Scrolled, width: CGFloat) -> CGRect? {
    guard scrolled.content > scrolled.shown + 0.5, scrolled.shown > 0 else { return nil }
    let inset = ToolCallsMetrics.panelScrollerInset
    let track = scrolled.shown - 2 * inset
    let height = max(track * scrolled.shown / scrolled.content, ToolCallsMetrics.scroller * 4)
    let travel = scrolled.content - scrolled.shown
    let fraction = min(max(scrolled.offset / travel, 0), 1)
    return CGRect(x: width - inset, y: inset + (track - height) * fraction, width: ToolCallsMetrics.scroller, height: height)
  }
}

/// One item, at its place.
struct ToolCallsItemView: View {
  let item: ToolCallsItem
  var follow = false

  private typealias M = ToolCallsMetrics
  private typealias S = StaticTranscriptStyle

  var body: some View {
    switch item.kind {
    case .label(let words):
      baseline(Text(words).font(Self.bold).foregroundStyle(Color(nsColor: S.secondaryInk)))
    case .value(let words):
      baseline(Text(words).font(Self.regular).foregroundStyle(Color(nsColor: S.primaryInk)))
    case .none:
      baseline(Text(ToolCallsLook.noneWords).font(Self.regular).foregroundStyle(Color(nsColor: S.secondaryInk)))
    case .mark(let glyph):
      TranscriptGlyphImage(glyph: glyph, badge: false, color: S.secondaryInk)
        .frame(width: item.frame.width, height: item.frame.height)
        .offset(x: item.frame.minX, y: item.frame.minY)
    case .field(let lines):
      // The box is SwiftUI's, as the approval card's fields are: a layer's own fill and
      // border never reach a view's drawing (`cacheDisplay`), so the pictures lacked them.
      ToolCallsField(lines: lines, follow: follow)
        .background(Self.fieldBox)
        .frame(width: item.frame.width, height: item.frame.height)
        .offset(x: item.frame.minX, y: item.frame.minY)
    case .card(let index, let count):
      ToolCallsCardBox(index: index, count: count)
        .frame(width: item.frame.width, height: item.frame.height)
        .offset(x: item.frame.minX, y: item.frame.minY)
    }
  }

  /// A field's box (`svg:343`): `fieldFill`, outlined `fieldStroke`, radius `fieldRadius`.
  static var fieldBox: some View {
    let shape = RoundedRectangle(cornerRadius: S.fieldRadius)
    return shape.fill(Color(nsColor: S.fieldFill))
      .overlay(shape.stroke(Color(nsColor: S.fieldStroke), lineWidth: S.hairlineWidth))
  }

  static let regular = Font(ToolCallsMetrics.font as CTFont)
  static let bold = Font(ToolCallsMetrics.boldFont as CTFont)

  /// A line of text with its baseline at the item's origin.
  private func baseline(_ text: some View) -> some View {
    text.lineLimit(1).fixedSize()
      .offset(x: item.frame.minX, y: item.frame.minY - M.ascender)
  }
}

/// A command's card (`svg:499-501`): `cardFill` in a `cardStroke` outline, radius 10, its
/// 32-point head in `cardHeadFill` reading "Command 1" in bold and "of 2" after it.
struct ToolCallsCardBox: View {
  let index: Int
  let count: Int

  private typealias M = ToolCallsMetrics
  private typealias S = StaticTranscriptStyle

  var body: some View {
    let radius = S.cellRadius
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: radius).fill(Color(nsColor: S.cardFill))
      UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
        .fill(Color(nsColor: S.cardHeadFill))
        .frame(height: M.cardHead)
      RoundedRectangle(cornerRadius: radius).stroke(Color(nsColor: S.cardStroke), lineWidth: S.hairlineWidth)
      HStack(alignment: .firstTextBaseline, spacing: M.cardOfGap) {
        Text(ToolCallsLook.cardTitle(index: index)).font(ToolCallsItemView.bold)
          .foregroundStyle(Color(nsColor: S.primaryInk))
        Text(ToolCallsLook.cardCount(count)).font(ToolCallsItemView.regular)
          .foregroundStyle(Color(nsColor: S.secondaryInk))
      }
      .lineLimit(1)
      .fixedSize()
      .offset(x: M.cardTextX, y: M.cardHeadBaseline - M.ascender)
    }
  }
}

extension ToolCallsLook {
  /// An empty stream's words (`svg:573`).
  static let noneWords = "None"

  /// A card's head: "Command 1", then "of 2" (`svg:501`).
  static func cardTitle(index: Int) -> String { "Command \(index)" }
  static func cardCount(_ count: Int) -> String { "of \(count)" }
}
