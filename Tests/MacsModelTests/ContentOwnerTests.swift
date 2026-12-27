import Foundation
import Testing

@testable import MacsModel

/// The content area's owner (050702 macs-6; 053951).
struct ContentOwnerTests {
  /// The keys rows had no key for before 050702.
  private let newKeys: [ItemKey] = [
    .location, .mcpServers, .resuming, .orphan(microspace: "m", conversation: "c"),
    .folder(microspace: "m", path: "a"), .reminder(microspace: "m", stamp: "t", id: "r"),
    .servicesGroup(scope: .top), .servicesGroup(scope: .macrospace),
    .process(microspace: "m", name: "p"), .mailNotMoved, .favourite(key: "fav:/x"),
    .favouritesHeading,
  ]

  @Test func noRowOwnsNothing() {
    #expect(ContentOwner.owner(of: .none) == nil)
  }

  @Test func theMacrospaceRowShowsNothing() {
    #expect(ContentOwner.owner(of: .row(.macrospace)) == nil)
  }

  @Test func everyOtherRowOwnsItsKey() {
    let keys: [ItemKey] =
      newKeys + [
        .macromail, .audit, .pacer, .providers, .microspace(id: "m"),
        .shell(microspace: "m", stamp: "t", name: "1"), .agent(microspace: "m", stamp: "t"),
        .viewer(microspace: "m", path: "a.md"),
      ]
    for key in keys { #expect(ContentOwner.owner(of: .row(key)) == key) }
  }

  @Test func twoAgentsRemindersHaveTwoOwners() {
    let one = ItemKey.reminder(microspace: "m", stamp: "t1", id: "r")
    let two = ItemKey.reminder(microspace: "m", stamp: "t2", id: "r")
    #expect(one != two)
  }

  @Test func theNewKeysRoundTrip() throws {
    for key in newKeys {
      let data = try JSONEncoder().encode(key)
      #expect(try JSONDecoder().decode(ItemKey.self, from: data) == key)
    }
  }

  @Test func onlyContentRowsHaveContent() {
    #expect(ContentOwner.hasContent(.agent(microspace: "m", stamp: "t")))
    #expect(ContentOwner.hasContent(.macromail))
    for key in newKeys { #expect(!ContentOwner.hasContent(key)) }
    #expect(!ContentOwner.hasContent(.macrospace))
  }

  /// A layout is stored only under a content owner: a folder or a reminder has none.
  @Test func aRowWithNoContentHasNoContentOwner() {
    for key in newKeys { #expect(ContentOwner.contentOwner(of: .row(key)) == nil) }
    #expect(ContentOwner.contentOwner(of: .none) == nil)
    #expect(ContentOwner.contentOwner(of: .row(.macrospace)) == nil)
    let agent = ItemKey.agent(microspace: "m", stamp: "t")
    #expect(ContentOwner.contentOwner(of: .row(agent)) == agent)
    #expect(ContentOwner.contentOwner(of: .row(.macromail)) == .macromail)
  }

  /// A viewer row owns its own key, apart from other viewers and agents. (A viewer that has
  /// gone never reaches here: the app has no owner for it; `ListRootTests` covers that.)
  @Test func aViewerRowOwnsItsOwnKey() {
    let viewer = ItemKey.viewer(microspace: "m", path: "a.md")
    let other = ItemKey.viewer(microspace: "m", path: "b.md")
    let agent = ItemKey.agent(microspace: "m", stamp: "t")
    #expect(ContentOwner.owner(of: .row(viewer)) == viewer)
    #expect(ContentOwner.contentOwner(of: .row(viewer)) == viewer)
    #expect(ContentOwner.owner(of: .row(viewer)) != ContentOwner.owner(of: .row(other)))
    #expect(ContentOwner.owner(of: .row(viewer)) != ContentOwner.owner(of: .row(agent)))
  }

  /// An older build can't read a newer key; it drops that entry and keeps the others (D6).
  @Test func aFileWithAnUnknownKeyStillReadsTheRest() throws {
    let good = LayoutFile.Entry(
      item: .macromail, layout: ItemLayout(), changed: Date(timeIntervalSince1970: 0))
    var file = LayoutFile(macrospace: "/m", items: [good])
    let data = try JSONEncoder().encode(file)
    var text = try #require(String(data: data, encoding: .utf8))
    // Add an entry whose key no build knows, by copying the good entry's JSON.
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var items = try #require(json["items"] as? [[String: Any]])
    var strange = items[0]
    strange["item"] = ["somethingNew": [String: String]()]
    items.append(strange)
    var edited = json
    edited["items"] = items
    text = String(data: try JSONSerialization.data(withJSONObject: edited), encoding: .utf8) ?? ""
    file = try JSONDecoder().decode(LayoutFile.self, from: Data(text.utf8))
    #expect(file.items.count == 1)
    #expect(file.items.first?.item == .macromail)
  }
}
