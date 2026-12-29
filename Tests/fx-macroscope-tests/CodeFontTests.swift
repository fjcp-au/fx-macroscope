import AppKit
import Testing

@testable import fx_macroscope

/// 022401: a fenced code block in rendered markdown is drawn fixed width.
@MainActor
@Suite("Code font")
struct CodeFontTests {
  @Test("the code font is fixed width at the body size")
  func codeFontIsFixedWidth() {
    let font = StaticMarkdownLayout.codeFont
    #expect(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
    #expect(font.pointSize == StaticMarkdownLayout.bodySize)
    let narrow = ("i" as NSString).size(withAttributes: [.font: font]).width
    let wide = ("W" as NSString).size(withAttributes: [.font: font]).width
    #expect(narrow == wide)
  }
}
