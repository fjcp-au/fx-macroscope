import AppKit
import MacsSharedCore
import SwiftUI
import Testing

@testable import fx_macroscope

/// The window colour's fill behind the Favourites column (item 021800), drawn by
/// `ImageRenderer` inside the sandbox: `FavouritesFill` alone, on a clear view, in light and
/// dark. It checks the fill's colour on every build; that the fill fills the column in a real
/// window is `OutsideWindowColumnsTests`'s.
@MainActor
struct FavouritesFillTests {
  /// The middle pixel of `content` drawn at 200 by 200 points, in sRGB.
  static func middle(of content: some View) throws -> NSColor {
    let renderer = ImageRenderer(content: content.frame(width: 200, height: 200))
    let image = try #require(renderer.cgImage, "the renderer draws")
    let rep = NSBitmapImageRep(cgImage: image)
    let colour = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2))
    return try #require(colour.usingColorSpace(.sRGB))
  }

  @Test(arguments: [false, true])
  func theFillIsTheWindowColour(dark: Bool) throws {
    let look = try #require(WindowColorLook.favourites(.named(.blue), dark: dark, active: true))
    let drawn = try Self.middle(of: Color.clear.modifier(FavouritesFill(look: look)))
    #expect(drawn.alphaComponent > 0.9, "opaque: \(drawn)")
    #expect(OutsideWindowColumnsTests.blue(drawn), "blue: \(drawn)")
  }

  /// Item 091502: with no window colour the column is still solid, so a colour behind it
  /// (red here, as under the window) doesn't show through; with a colour, the same.
  @Test(arguments: [false, true])
  func theColumnIsOpaqueOverAColour(coloured: Bool) throws {
    let look = coloured ? WindowColorLook.favourites(.named(.blue), dark: false, active: true) : nil
    let drawn = try Self.middle(
      of: ZStack {
        Color(.sRGB, red: 1, green: 0, blue: 0)
        Color.clear.modifier(FavouritesFill(look: look))
      })
    #expect(drawn.alphaComponent > 0.99, "opaque: \(drawn)")
    #expect(
      !(drawn.redComponent > 0.8 && drawn.greenComponent < 0.3 && drawn.blueComponent < 0.3),
      "the red behind doesn't show: \(drawn)")
  }
}
