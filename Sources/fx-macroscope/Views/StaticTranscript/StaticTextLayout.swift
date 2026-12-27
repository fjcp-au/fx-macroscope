import AppKit

/// One text piece laid out by TextKit 1, as `draw(with:options:)` lays it out
/// (`.usesLineFragmentOrigin`, `.usesFontLeading`, the piece's width, no padding): built only
/// when a selection needs it (a click, a drag, a highlight), never while the mouse just moves.
@MainActor
final class StaticTextLayout {
  let string: NSAttributedString
  let width: CGFloat
  private let storage: NSTextStorage
  private let manager = NSLayoutManager()
  private let container: NSTextContainer

  init(_ string: NSAttributedString, width: CGFloat) {
    self.string = string
    self.width = width
    storage = NSTextStorage(attributedString: string)
    container = NSTextContainer(size: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    manager.usesFontLeading = true
    manager.addTextContainer(container)
    storage.addLayoutManager(manager)
    manager.ensureLayout(for: container)
  }

  /// The height TextKit lays it out at (for the tests' check against the drawn height).
  var usedHeight: CGFloat { ceil(manager.usedRect(for: container).height) }

  /// The insertion point nearest `point` (the piece's own coordinates): before or after the
  /// character under it, by which half it is in.
  func index(at point: CGPoint) -> Int {
    guard string.length > 0 else { return 0 }
    var fraction: CGFloat = 0
    let index = manager.characterIndex(
      for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
    return min(fraction > 0.5 ? index + 1 : index, string.length)
  }

  /// The character drawn under `point` (the piece's own coordinates): nil beside the text,
  /// past a line's end or below the last line (a link's click).
  func character(at point: CGPoint) -> Int? {
    guard string.length > 0 else { return nil }
    let glyph = manager.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: nil)
    let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    guard rect.contains(point) else { return nil }
    let index = manager.characterIndexForGlyph(at: glyph)
    return index < string.length ? index : nil
  }

  /// The rects a range covers, line by line, in the piece's own coordinates.
  func rects(for range: NSRange) -> [CGRect] {
    guard range.length > 0, string.length > 0 else { return [] }
    let clamped = NSIntersectionRange(range, NSRange(location: 0, length: string.length))
    guard clamped.length > 0 else { return [] }
    let glyphs = manager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
    var rects: [CGRect] = []
    manager.enumerateEnclosingRects(
      forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
      in: container
    ) { rect, _ in rects.append(rect) }
    return rects
  }

  /// The word round an index (a double-click's).
  func word(at index: Int) -> NSRange {
    guard string.length > 0 else { return NSRange(location: 0, length: 0) }
    return string.doubleClick(at: min(max(index, 0), string.length - 1))
  }

  /// The paragraph round an index (a triple-click's), without its line end.
  func paragraph(at index: Int) -> NSRange {
    let text = string.string as NSString
    guard text.length > 0 else { return NSRange(location: 0, length: 0) }
    var range = text.paragraphRange(for: NSRange(location: min(max(index, 0), text.length - 1), length: 0))
    while range.length > 0,
      let scalar = UnicodeScalar(text.character(at: range.location + range.length - 1)),
      CharacterSet.newlines.contains(scalar)
    {
      range.length -= 1
    }
    return range
  }
}
