import AppKit
import QuartzCore
import Testing

@testable import fx_macroscope

/// The mask that stops a divider at the banners (item 092924), on plain layers: the
/// pixels are `OutsideWindowColumnsTests.theDividerStopsAtTheBanner`'s.
@MainActor
struct DividerCutTests {
  let bounds = NSRect(x: 0, y: 0, width: 5, height: 640)
  let covered = NSRect(x: 0, y: 546, width: 5, height: 28)

  @Test func aCoveredPartIsCutOutOfTheMask() throws {
    let layer = CALayer()
    DividerCut.apply(covered, to: layer, bounds: bounds)
    let shape = try #require(layer.mask as? CAShapeLayer)
    #expect(shape.name == DividerCut.maskName)
    #expect(shape.fillRule == .evenOdd)
    #expect(shape.path == DividerCut.maskPath(bounds: bounds, covered: covered))
  }

  @Test func nothingCoveredTakesTheMaskOff() {
    let layer = CALayer()
    DividerCut.apply(covered, to: layer, bounds: bounds)
    DividerCut.apply(.zero, to: layer, bounds: bounds)
    #expect(layer.mask == nil)
    #expect(DividerCut.maskPath(bounds: bounds, covered: .zero) == nil)
  }

  @Test func theSameCutKeepsItsMask() {
    let layer = CALayer()
    DividerCut.apply(covered, to: layer, bounds: bounds)
    let first = layer.mask
    DividerCut.apply(covered, to: layer, bounds: bounds)
    #expect(layer.mask === first)
  }

  @Test func aMaskAppKitSetIsLeftAlone() {
    let layer = CALayer()
    let theirs = CALayer()
    layer.mask = theirs
    DividerCut.apply(covered, to: layer, bounds: bounds)
    #expect(layer.mask === theirs)
    DividerCut.apply(.zero, to: layer, bounds: bounds)
    #expect(layer.mask === theirs)
  }

  @Test func onlyAppKitsDividerViewsAreCut() {
    #expect(!DividerCut.isDivider(NSView()))
  }
}
