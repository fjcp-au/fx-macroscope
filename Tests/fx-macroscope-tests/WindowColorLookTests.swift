import AppKit
import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// How the window colour is drawn: the band colour in light and dark, active and inactive,
/// and the Favourites column's look on it (item 20261201002827).
@MainActor
@Suite("Window color look")
struct WindowColorLookTests {
  @Test func theBandDiffersInLightAndDark() {
    let light = WindowColorLook.band(.named(.blue), dark: false, active: true)
    let dark = WindowColorLook.band(.named(.blue), dark: true, active: true)
    #expect(light != dark)
  }

  @Test func theInactiveBandIsAFainterTintNotNone() {
    let white = RGBA(red: 1, green: 1, blue: 1)
    let red = RGBA(red: 1, green: 0, blue: 0)
    let active = WindowColor.mix(
      red, over: white, strength: WindowColor.bandStrength(dark: false, active: true))
    let inactive = WindowColor.mix(
      red, over: white, strength: WindowColor.bandStrength(dark: false, active: false))
    #expect(inactive.green > active.green, "fainter")
    #expect(inactive.green < 1, "still tinted")
  }

  @Test func anRGBColourIsUsedAsGiven() {
    let color = WindowColorLook.nsColor(.rgb(RGBA(red: 1, green: 0.5, blue: 0, alpha: 0.5)))
      .usingColorSpace(.sRGB)
    #expect(color?.redComponent == 1)
    #expect(abs((color?.greenComponent ?? 0) - 0.5) < 1e-6)
    #expect(abs((color?.alphaComponent ?? 0) - 0.5) < 1e-6)
  }

  @Test func everyNameHasItsSystemColour() {
    #expect(WindowColor.Name.red.nsColor == .systemRed)
    #expect(WindowColor.Name.brown.nsColor == .systemBrown)
    #expect(Set(WindowColor.Name.allCases.map(\.nsColor)).count == WindowColor.Name.allCases.count)
  }

  @Test func aPaletteNamesSwatchIsItsOwnColour() {
    let navy = WindowColor.Name.navy.nsColor.usingColorSpace(.sRGB)
    #expect(abs((navy?.redComponent ?? 0) - 0x33 / 255.0) < 1e-6)
    #expect(abs((navy?.blueComponent ?? 0) - 0x88 / 255.0) < 1e-6)
  }

  @Test func aPaletteNamesBandIsItsOwnForTheMode() {
    /// A band's sRGB components, resolved (SwiftUI's `Color ==` isn't a value comparison).
    func components(_ color: Color) -> [Double] {
      guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return [] }
      return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
    }
    func near(_ a: [Double], _ hex: UInt32) -> Bool {
      let b = RGBA(hex: hex)
      return a.count == 3 && zip(a, [b.red, b.green, b.blue]).allSatisfy { abs($0 - $1) < 1e-4 }
    }
    let light = components(WindowColorLook.band(.named(.navy), dark: false, active: true))
    #expect(near(light, 0x867DB5), "\(light)")
    let dark = components(WindowColorLook.band(.named(.navy), dark: true, active: true))
    #expect(near(dark, 0x332866), "\(dark)")
    let inactive = components(WindowColorLook.band(.named(.navy), dark: false, active: false))
    #expect(!near(inactive, 0x867DB5), "fainter")
  }

  // MARK: The Dock menu's dot (the Dock ignores an item's image)

  @Test func everyNameHasADockDot() {
    #expect(WindowColorLook.dockDot(.named(.blue)) == "🔵")
    #expect(WindowColorLook.dockDot(.named(.red)) == "🔴")
    #expect(WindowColorLook.dockDot(.named(.purple)) == "🟣")
    #expect(WindowColorLook.dockDot(.named(.navy)) == "🔵")
    #expect(WindowColorLook.dockDot(.named(.ink)) == "⚫")
    #expect(WindowColorLook.dockDot(.named(.vermilion)) == "🟠")
    #expect(WindowColorLook.dockDot(.named(.cream)) == "🟡")
    #expect(WindowColorLook.dockDot(.named(.stone)) == "⚪")
    #expect(WindowColorLook.dockDot(.named(.magenta)) == "🔴")
    for name in WindowColor.Name.allCases {
      #expect(!WindowColorLook.dockDot(.named(name)).isEmpty, "\(name)")
    }
  }

  @Test func anRGBColoursDockDotIsByHue() {
    let dot = { (r: Double, g: Double, b: Double) in
      WindowColorLook.dockDot(.rgb(RGBA(red: r, green: g, blue: b)))
    }
    #expect(dot(1, 0, 0) == "🔴")
    #expect(dot(0, 0.8, 0) == "🟢")
    #expect(dot(0.1, 0.3, 1) == "🔵")
    #expect(dot(1, 0.6, 0) == "🟠")
    #expect(dot(0.5, 0.3, 0.1) == "🟤")
    #expect(dot(0.9, 0.9, 0.9) == "⚪")
    #expect(dot(0.1, 0.1, 0.1) == "⚫")
  }

  @Test func theDockTitleHasTheDotOnlyWithAColour() {
    #expect(WindowColorLook.dockTitle("engineer", color: .named(.blue)) == "🔵 engineer")
    #expect(WindowColorLook.dockTitle("engineer", color: nil) == "engineer")
  }

  // MARK: The Favourites column (item 20261201002827)

  @Test func favouritesHasALookOnlyWithAColour() {
    #expect(WindowColorLook.favourites(.named(.blue), dark: false, active: true) != nil)
    #expect(WindowColorLook.favourites(nil, dark: false, active: true) == nil)
  }

  @Test func favouritesFillIsTheBandColour() {
    func components(_ color: Color) -> [Double] {
      guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return [] }
      return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
    }
    for color in [WindowColor.named(.navy), .named(.blue)] {
      for (dark, active) in [(false, true), (true, false)] {
        let look = WindowColorLook.favourites(color, dark: dark, active: active)
        let fill = components(look?.fill ?? .clear)
        let band = components(WindowColorLook.band(color, dark: dark, active: active))
        #expect(fill.count == 4 && zip(fill, band).allSatisfy { abs($0 - $1) < 1e-4 })
      }
    }
  }

  /// Every name's fill, in light and dark, active and inactive, picks the scheme whose pure
  /// black or white text is at least WCAG's 4.5:1 against it. The better of black or white
  /// is always at least about 4.58:1, so this checks the arithmetic and that every name has
  /// a look; `lightFillsTakeDarkTextAndDarkFillsLight` checks the choice itself. The real
  /// label (about 85%) and secondary (about 50%) colours read lower than pure black or white.
  @Test func favouritesRowsReadOnEveryColour() {
    var colors = WindowColor.Name.allCases.map { WindowColor.named($0) }
    colors += [.rgb(RGBA(red: 1, green: 1, blue: 0)), .rgb(RGBA(red: 0, green: 0, blue: 0.3))]
    for color in colors {
      for dark in [false, true] {
        for active in [false, true] {
          let fill = WindowColorLook.bandRGBA(color, dark: dark, active: active)
          let scheme = WindowColorLook.textScheme(over: fill)
          let text: Double = scheme == .light ? 0 : 1
          let ratio = WindowColorLook.contrast(WindowColorLook.luminance(fill), text)
          #expect(ratio >= 4.5, "\(color) dark \(dark) active \(active): \(ratio)")
          #expect(WindowColorLook.favourites(color, dark: dark, active: active)?.scheme == scheme)
        }
      }
    }
  }

  @Test func lightFillsTakeDarkTextAndDarkFillsLight() {
    #expect(WindowColorLook.textScheme(over: RGBA(hex: 0xEEE88E)) == .light, "yellow, light")
    #expect(WindowColorLook.textScheme(over: RGBA(hex: 0x0E141E)) == .dark, "ink, dark")
    #expect(WindowColorLook.textScheme(over: RGBA(hex: 0x5E6878)) == .dark, "ink, light mode")
    #expect(WindowColorLook.textScheme(over: RGBA(hex: 0xA49D3C)) == .light, "yellow, dark mode")
  }

  @Test func contrastIsWCAGs() {
    #expect(abs(WindowColorLook.contrast(0, 1) - 21) < 1e-9)
    #expect(WindowColorLook.contrast(0.5, 0.5) == 1)
    #expect(abs(WindowColorLook.luminance(RGBA(red: 1, green: 1, blue: 1)) - 1) < 1e-9)
  }

  @Test func aColouredWindowGivesFavouritesItsLook() throws {
    let (scratch, root, manager, _) = try Self.colouredMacrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    #expect(WindowColorLook.favourites(model.windowColor, dark: false, active: true) != nil)
    _ = scratch
  }

  // MARK: The colour reaches the window (item 20261124124407)

  /// A macrospace whose config sets `color`, the config a symlink to a file elsewhere, as
  /// fx-agents' is (to fx-agents-arch's `macrospace/config.toml`), with the real file's
  /// comments and other programs' tables; and a manager reading it with an empty user dir.
  static func colouredMacrospace() throws -> (ScratchDir, URL, WindowManager, MacroSpaceSettings) {
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try scratch.dir("elsewhere")
    try scratch.dir("user")
    try scratch.dir("ms/a/.microspace")
    let real = scratch.url.appendingPathComponent("elsewhere/config.toml")
    try Data(
      """
      # This folder is a macrospace.
      format  = "fx-macrospace-config"
      version = 2
      coordinator = "arch"
      exclude = [
          ".*",
          "target",
      ]

      [macroscope]
      # The window's colour.
      color = "blue"

      [macroharness]
      tmp-sweep = "delete"

      """.utf8
    ).write(to: real)
    try FileManager.default.createSymbolicLink(
      at: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"),
      withDestinationURL: real)
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
      .resolvingSymlinksInPath()
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "color-\(UUID())")!)
    let manager = makeManager(user: scratch.url.appendingPathComponent("user"), settings: settings)
    return (scratch, root, manager, settings)
  }

  static func makeManager(user: URL, settings: MacroSpaceSettings) -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = settings
    manager.readFolder = { try MacroSpaceFolder.open($0, userDirectory: user) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    return manager
  }

  @Test func openingAMacrospaceGivesItsWindowTheColour() throws {
    let (scratch, root, manager, _) = try Self.colouredMacrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    #expect(model.windowColor == .named(.blue))
    #expect(model.macrospace?.config.colorProblem == nil)
    _ = scratch
  }

  @Test func aRelaunchGivesTheReopenedWindowTheColour() throws {
    let (scratch, root, manager, settings) = try Self.colouredMacrospace()
    _ = manager.openMacroSpace(at: root)
    let next = Self.makeManager(user: scratch.url.appendingPathComponent("user"), settings: settings)
    next.reopenMacroSpaces()
    let model = try #require(next.entries.first?.model)
    #expect(model.macrospace?.root.path == root.path)
    #expect(model.windowColor == .named(.blue))
  }

  @Test func theDockMenusRecentAgentsCarryTheDot() throws {
    let (scratch, root, manager, _) = try Self.colouredMacrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    let microspace = try #require(model.store.microspaces.first)
    _ = try #require(model.newSession(in: microspace.id))
    // An item's target is weak: the owner must outlive the check.
    let owner = DockMenuOwner(manager: manager)
    let recents = owner.menu().items.dropFirst(4)
    defer { withExtendedLifetime(owner) {} }
    #expect(!recents.isEmpty)
    #expect(recents.allSatisfy { $0.title.hasPrefix("🔵 ") }, "\(recents.map(\.title))")
    _ = scratch
  }
}
