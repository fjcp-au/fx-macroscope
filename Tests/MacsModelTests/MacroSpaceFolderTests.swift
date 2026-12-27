import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

struct MacroSpaceFolderTests {
  let scratch: ScratchDir

  init() throws { scratch = try ScratchDir() }

  static let designConfig = """
    # This folder is a macrospace: its microspaces are found by walking it.
    format  = "fx-macrospace-config"
    version = 2

    # Directories whose names match any of these patterns (fnmatch, case-sensitive) are not walked.
    exclude = [
        ".*",
        "__*",
        "node_modules",
        "target",
    ]
    """

  private func macrospace(_ config: String = designConfig) throws -> URL {
    let marker = try scratch.dir("root/.macrospace")
    try config.write(to: marker.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
    return marker.deletingLastPathComponent()
  }

  private func names(_ urls: [URL], under root: URL) -> [String] {
    let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
    return urls.map { String($0.path.dropFirst(base.count)) }
  }

  @Test func theDesignsConfigReads() throws {
    let folder = try MacroSpaceFolder.open(try macrospace())
    #expect(folder.config.exclude == [".*", "__*", "node_modules", "target"])
    #expect(folder.name == "root")
    #expect(folder.settingsKey == "local:" + folder.root.path)
  }

  @Test func aConfigWithoutExcludeWalksWithTheDefault() throws {
    let folder = try MacroSpaceFolder.open(try macrospace("format = 'fx-macrospace-config'\nversion = 2 # two\n"))
    #expect(folder.config.exclude == MacroSpaceFolder.Config.defaultExclude)
  }

  @Test func aFolderWithoutTheMarkerIsRefused() throws {
    let plain = try scratch.dir("plain")
    #expect(throws: MacroSpaceFolder.Error.self) { try MacroSpaceFolder.open(plain) }
  }

  @Test(arguments: [
    "format = \"fx-macrospace\"\nversion = 1\n",
    "format = \"fx-macrospace-config\"\nversion = 1\n",
    "format = \"something-else\"\nversion = 2\n",
    "version = 2\n",
    "format = \"fx-macrospace-config\"\n",
    "",
  ])
  func anotherFormatOrVersionIsRefused(config: String) throws {
    let root = try macrospace(config)
    #expect(throws: MacroSpaceFolder.Error.self) { try MacroSpaceFolder.open(root) }
  }

  @Test func aNewerVersionSaysToUpdate() throws {
    let root = try macrospace("format = \"fx-macrospace-config\"\nversion = 3\n")
    do {
      _ = try MacroSpaceFolder.open(root)
      Issue.record("opened")
    } catch {
      #expect(error.localizedDescription.contains("update FXMacroscope"))
      #expect(error.localizedDescription.contains(".macrospace/config.toml"), "names the file")
    }
  }

  @Test func theWalkGoesInNameOrderAndStopsAtEachMicrospace() throws {
    let root = try macrospace()
    try scratch.dir("root/b-space/.microspace")
    try scratch.dir("root/b-space/inner/.microspace")  // inside a microspace: not walked
    try scratch.dir("root/a-group/z-space/.microspace")
    try scratch.dir("root/a-group/m-space/.microspace")
    try scratch.dir("root/C-space/.microspace")  // upper case sorts first
    try scratch.dir("root/empty")
    let folder = try MacroSpaceFolder.open(root)
    #expect(
      names(folder.walk(), under: root) == ["C-space", "a-group/m-space", "a-group/z-space", "b-space"])
  }

  @Test func theWalkSkipsExcludedNamesAndSymlinks() throws {
    let root = try macrospace()
    try scratch.dir("root/.hidden/space/.microspace")
    try scratch.dir("root/__parked/space/.microspace")
    try scratch.dir("root/node_modules/space/.microspace")
    try scratch.dir("root/proj/target/space/.microspace")
    let real = try scratch.dir("elsewhere/space/.microspace").deletingLastPathComponent()
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("linked"), withDestinationURL: real)
    try scratch.dir("root/kept/.microspace")
    try scratch.dir("root/_common/shared/.microspace")  // one underscore is walked
    let folder = try MacroSpaceFolder.open(root)
    #expect(names(folder.walk(), under: root) == ["_common/shared", "kept"])
  }

  @Test func theRootIsFoundAboveAPath() throws {
    let root = try macrospace()
    let deep = try scratch.dir("root/group/space/sub")
    let resolved = root.standardizedFileURL.resolvingSymlinksInPath().path
    #expect(MacroSpaceFolder.root(containing: deep)?.path == resolved)
    // The scratch directory may itself sit inside a macrospace (the workspace's tmp/
    // under fx-agents/), so outside the fixture only "not this one" can be said.
    #expect(MacroSpaceFolder.root(containing: try scratch.dir("outside"))?.path != resolved)
    #expect(MacroSpaceFolder.root(containing: URL(fileURLWithPath: "/")) == nil)
  }

  @Test func containsIsThePathOrBelow() throws {
    let folder = try MacroSpaceFolder.open(try macrospace())
    #expect(folder.contains(folder.root))
    #expect(folder.contains(folder.root.appendingPathComponent("a/b")))
    #expect(!folder.contains(folder.root.deletingLastPathComponent().appendingPathComponent("rootish")))
  }

  // MARK: Making one (New Macrospace…)

  @Test func theDefaultConfigIsTheDesignsExample() {
    #expect(MacroSpaceFolder.defaultConfigText == Self.designConfig + "\n")
  }

  @Test func createWritesTheDefaultConfigAndOpens() throws {
    let plain = try scratch.dir("fresh")
    let folder = try MacroSpaceFolder.create(at: plain)
    #expect(folder.name == "fresh")
    #expect(folder.config.exclude == MacroSpaceFolder.Config.defaultExclude)
    let written = try String(
      contentsOf: plain.appendingPathComponent(".macrospace/config.toml"), encoding: .utf8)
    #expect(written == MacroSpaceFolder.defaultConfigText)
  }

  @Test func createNeverWritesOverAMarker() throws {
    let root = try macrospace("format = 'fx-macrospace-config'\nversion = 2\n# hand-edited\n")
    #expect(throws: MacroSpaceFolder.Error.exists(root.standardizedFileURL.resolvingSymlinksInPath())) {
      try MacroSpaceFolder.create(at: root)
    }
    let kept = try String(
      contentsOf: root.appendingPathComponent(".macrospace/config.toml"), encoding: .utf8)
    #expect(kept.contains("# hand-edited"))
  }

  @Test func theMacrospaceAboveIsTheNearestStrictlyAbove() throws {
    let root = try macrospace()
    let resolved = root.standardizedFileURL.resolvingSymlinksInPath().path
    #expect(MacroSpaceFolder.root(above: try scratch.dir("root/group/new"))?.path == resolved)
    #expect(MacroSpaceFolder.root(above: root)?.path != resolved, "not the folder itself")
    #expect(MacroSpaceFolder.root(above: URL(fileURLWithPath: "/")) == nil)
  }

  @Test func aMacrospaceBelowIsFoundTheWayTheWalkWouldGo() throws {
    let outer = try scratch.dir("outer")
    #expect(MacroSpaceFolder.macrospace(below: outer) == nil)
    try scratch.dir("outer/.hidden/.macrospace")  // excluded: not walked
    try scratch.dir("outer/space/.microspace")
    try scratch.dir("outer/space/inner/.macrospace")  // inside a microspace: not walked
    #expect(MacroSpaceFolder.macrospace(below: outer) == nil)
    try scratch.dir("outer/group/deep/.macrospace")
    #expect(MacroSpaceFolder.macrospace(below: outer)?.lastPathComponent == "deep")
  }

  @Test func theSearchBelowGivesUpAtItsBudget() throws {
    let outer = try scratch.dir("wide")
    for index in 0..<5 { try scratch.dir("wide/d\(index)") }
    try scratch.dir("wide/d4/x/.macrospace")
    #expect(MacroSpaceFolder.macrospace(below: outer, budget: 3) == nil)
    #expect(MacroSpaceFolder.macrospace(below: outer)?.lastPathComponent == "x")
  }

  @Test func theTOMLReaderTakesQuotesCommentsAndInlineArrays() {
    let toml = TopLevelTOML(
      """
      a = "x # not a comment" # a comment
      b = 'lit'
      list = ["one", 'two'] # done
      [table]
      after = "ignored"
      """)
    #expect(toml.string("a") == "x # not a comment")
    #expect(toml.string("b") == "lit")
    #expect(toml.strings("list") == ["one", "two"])
    #expect(toml.string("after") == nil)
  }
}
