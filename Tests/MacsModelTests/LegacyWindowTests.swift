import Foundation
import Testing

@testable import MacsModel

/// The one window's old settings keys (macs-22): read as the layout file's first window
/// record, and deleted once the file has it.
struct LegacyWindowTests {
  let defaults: UserDefaults
  let settings: MacroSpaceSettings
  let key = "/m"

  init() throws {
    defaults = try #require(UserDefaults(suiteName: "legacy-window-\(UUID())"))
    settings = MacroSpaceSettings(defaults: defaults)
  }

  @Test func anAutosavedFrameReadsAsItsRect() {
    let rect = MacroSpaceSettings.rect(fromFrameDescriptor: "10 20 800 600 0 0 1512 944 ")
    #expect(rect == CGRect(x: 10, y: 20, width: 800, height: 600))
    #expect(MacroSpaceSettings.rect(fromFrameDescriptor: "10 20 0 600") == nil)
    #expect(MacroSpaceSettings.rect(fromFrameDescriptor: "nonsense") == nil)
  }

  @Test func aMacrospacesKeysBecomeItsWindowAndThenGo() {
    let sidebar = MacroSpaceFolder.SidebarState(
      collapsed: ["a"], expanded: ["b"], showsHiddenFiles: true, root: "b")
    let selection = MacroSpaceSettings.Selection(microspace: "/m/a", conversation: "s")
    settings.setSidebar(sidebar, for: key)
    settings.setSelection(selection, for: key)
    settings.setSidebarWidth(240, for: key)
    settings.setFavouritesWidth(180, for: key)
    settings.setFavouritesHidden(true, for: key)
    defaults.set("10 20 800 600 0 0 1512 944 ", forKey: MacroSpaceSettings.frameKey(for: key))
    let record = settings.legacyWindow(for: key, id: "w")
    #expect(record.id == "w")
    #expect(record.sidebar == sidebar)
    #expect(record.selection == selection)
    #expect(record.rect == CGRect(x: 10, y: 20, width: 800, height: 600))
    #expect(record.navigationWidth == 240 && record.favouritesWidth == 180)
    #expect(record.favouritesHidden == true)
    #expect(!record.navigationHidden)

    settings.removeLegacyWindow(for: key)
    let gone = settings.legacyWindow(for: key, id: "w")
    #expect(gone == WindowRecord(id: "w"))
    #expect(settings.sidebar(for: key) == nil)
    #expect(defaults.object(forKey: MacroSpaceSettings.frameKey(for: key)) == nil)
  }

  /// Show Services is kept beside Show Hidden Files, and a state saved before it reads as
  /// on (item 133730).
  @Test func showServicesIsKeptAndAnOldStateReadsAsOn() {
    settings.setSidebar(.init(collapsed: ["a"], showsServices: false), for: key)
    #expect(settings.sidebar(for: key)?.showsServices == false)
    defaults.removeObject(forKey: MacroSpaceSettings.servicesPrefix + key)
    #expect(settings.sidebar(for: key)?.showsServices == true)
    settings.anonymousSidebar = .init(showsServices: false)
    #expect(!settings.anonymousSidebar.showsServices)
    settings.removeLegacyWindow(for: AnonymousMacroSpace.settingsKey)
    #expect(settings.anonymousSidebar.showsServices)
  }

  @Test func theAnonymousMacrospaceReadsItsOwnKeys() {
    let anonymous = AnonymousMacroSpace.settingsKey
    let sidebar = MacroSpaceFolder.SidebarState(collapsed: ["x"], root: "y")
    settings.anonymousSidebar = sidebar
    settings.setSidebar(.init(collapsed: ["other"]), for: key)
    #expect(settings.legacyWindow(for: anonymous, id: "w").sidebar == sidebar)
    settings.removeLegacyWindow(for: anonymous)
    #expect(settings.anonymousSidebar == .init())
    #expect(settings.sidebar(for: key) != nil, "another macrospace's keys stay")
  }
}
