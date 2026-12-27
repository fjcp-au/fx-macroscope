import CoreGraphics
import Testing

@testable import fx_macroscope

/// A tab's centred group (the Finder tabs design, step 2): the icon, the name and the
/// progress centred in the room, and the order they go in as it narrows.
@Suite("Tab group layout")
struct TabGroupLayoutTests {
  private static let icon = CGSize(width: 14, height: 14)
  private static let name = CGSize(width: 60, height: 16)
  private static let progress = CGSize(width: 40, height: 4)
  /// The whole group: 14 + 4 + 60 + 4 + 40.
  private static let whole: CGFloat = 122

  private static func layout(_ width: CGFloat) -> TabGroupLayout {
    TabGroupLayout(
      room: CGRect(x: 10, y: 0, width: width, height: 22), icon: icon, name: name,
      progress: progress)
  }

  @Test func roomForAllCentresTheGroup() throws {
    let group = Self.layout(200)
    let icon = try #require(group.icon)
    let progress = try #require(group.progress)
    #expect(icon.minX == 10 + (200 - Self.whole) / 2)
    #expect(group.name.minX == icon.maxX + TabGroupLayout.gap)
    #expect(progress.minX == group.name.maxX + TabGroupLayout.gap)
    #expect(progress.maxX == 10 + (200 + Self.whole) / 2)
    #expect(group.name.width == Self.name.width)
    for part in [icon, group.name, progress] { #expect(part.midY == 11, "centred in the height") }
  }

  @Test func theProgressGoesFirst() {
    let group = Self.layout(Self.whole - 1)
    #expect(group.progress == nil)
    #expect(group.icon != nil)
    #expect(group.name.width == Self.name.width)
  }

  @Test func thenTheIcon() {
    let group = Self.layout(Self.name.width + 10)
    #expect(group.progress == nil && group.icon == nil)
    #expect(group.name.width == Self.name.width)
    #expect(group.name.midX == 10 + (Self.name.width + 10) / 2)
  }

  @Test func thenTheNameIsCutShort() {
    let group = Self.layout(30)
    #expect(group.progress == nil && group.icon == nil)
    #expect(group.name.width == 30)
    #expect(group.name.minX == 10)
  }

  @Test func noRoomLeavesAnEmptyName() {
    let group = TabGroupLayout(
      room: CGRect(x: 4, y: 0, width: -6, height: 22), icon: Self.icon, name: Self.name,
      progress: nil)
    #expect(group.icon == nil)
    #expect(group.name.width == 0)
  }

  @Test func aTabWithoutAnIconOrProgressIsItsName() {
    let group = TabGroupLayout(
      room: CGRect(x: 0, y: 0, width: 100, height: 22), icon: nil, name: Self.name, progress: nil)
    #expect(group.icon == nil && group.progress == nil)
    #expect(group.name.minX == 20)
  }
}
