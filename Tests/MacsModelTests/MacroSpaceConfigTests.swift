import Foundation
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import MacsModel

/// Config v2 (fx-agents-arch's `docs/config-v2-design.md`): the macrospace config's
/// layers, its header and `[macroscope]`.
struct MacroSpaceConfigTests {
  let scratch: ScratchDir
  let header = "format  = \"fx-macrospace-config\"\nversion = 2\n"

  init() throws { scratch = try ScratchDir() }

  private var user: URL { scratch.url.appendingPathComponent("user") }
  private var root: URL { scratch.url.appendingPathComponent("ms") }

  /// Writes `text` to `name` under the scratch dir, making its folder.
  private func write(_ text: String, _ name: String) throws {
    let url = scratch.url.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  private func open() throws -> MacroSpaceFolder {
    try MacroSpaceFolder.open(root, userDirectory: user)
  }

  // MARK: Where the files are

  @Test func theUserDirectoryIsTheSuites() {
    #expect(
      MacroSpaceConfig.userDirectory(environment: ["HOME": "/Users/x"]).path
        == "/Users/x/.config/fx-agents")
    #expect(
      MacroSpaceConfig.userDirectory(environment: ["HOME": "/Users/x", "XDG_CONFIG_HOME": "/c"])
        .path == "/c/fx-agents")
    #expect(
      MacroSpaceConfig.userDirectory(environment: ["HOME": "/Users/x", "XDG_CONFIG_HOME": ""])
        .path == "/Users/x/.config/fx-agents", "an empty XDG_CONFIG_HOME is unset")
  }

  @Test func theFilesAreBroadestFirst() {
    let files = MacroSpaceConfig.files(
      userDirectory: URL(fileURLWithPath: "/u"), macrospace: URL(fileURLWithPath: "/m"))
    #expect(
      files.map(\.path) == [
        "/u/macrospace.toml", "/u/macrospace.local.toml", "/m/.macrospace/config.toml",
        "/m/.macrospace/config.local.toml",
      ])
  }

  // MARK: Layering

  @Test func noFilesButTheMarkerGiveTheDefaults() throws {
    try write(header, "ms/.macrospace/config.toml")
    let config = try open().config
    #expect(config.exclude == MacroSpaceConfig.defaultExclude)
    #expect(config.sharePort == nil)
  }

  @Test func theNarrowestExcludeWinsWhole() throws {
    try write(header + "exclude = ['a', 'b']\n", "user/macrospace.toml")
    try write(header, "ms/.macrospace/config.toml")
    #expect(try open().config.exclude == ["a", "b"], "the user's, over the default")
    try write(header + "exclude = [\n  'c',\n]\n", "ms/.macrospace/config.toml")
    #expect(try open().config.exclude == ["c"], "the macrospace's, whole: not merged")
    try write(header + "exclude = []\n", "ms/.macrospace/config.local.toml")
    #expect(try open().config.exclude == [], "the local file's, even empty")
  }

  @Test func theNarrowestSharePortWins() throws {
    try write(header + "[macroscope]\nshare-port = 50000\n", "user/macrospace.toml")
    try write(header, "ms/.macrospace/config.toml")
    #expect(try open().config.sharePort == 50000)
    try write(header + "[macroscope]\nshare-port = 50001\n", "user/macrospace.local.toml")
    #expect(try open().config.sharePort == 50001)
    try write(header + "[macroscope]\nshare-port = 50002\n", "ms/.macrospace/config.local.toml")
    #expect(try open().config.sharePort == 50002)
  }

  @Test func theNarrowestColorWinsAndNoneClearsIt() throws {
    try write(header, "ms/.macrospace/config.toml")
    #expect(try open().config.color == nil, "unset is none")
    try write(header + "[macroscope]\ncolor = \"teal\"\n", "ms/.macrospace/config.toml")
    #expect(try open().config.color == .named(.teal))
    try write(header + "[macroscope]\ncolor = '#FF8000'\n", "ms/.macrospace/config.local.toml")
    #expect(
      try open().config.color == .rgb(RGBA(red: 1, green: 128.0 / 255, blue: 0)),
      "the local file wins")
    try write(header + "[macroscope]\ncolor = \"none\"\n", "ms/.macrospace/config.local.toml")
    #expect(try open().config.color == nil, "none in the local file clears the shared colour")
  }

  @Test(arguments: ["\"plum\"", "\"#12345\"", "\"#GG0000\"", "teal", "3"])
  func aBadColorWarnsAndShowsNoColour(value: String) throws {
    try write(
      header + "[macroscope]\nshare-port = 50000\ncolor = \(value)\n", "ms/.macrospace/config.toml")
    let config = try open().config
    #expect(config.color == nil)
    #expect(config.sharePort == 50000, "the macrospace still opens, its other keys read")
    #expect(config.colorProblem?.contains("`color = ") == true, "names the key")
  }

  @Test func aGoodColorInANarrowerFileReplacesTheWarning() throws {
    try write(header + "[macroscope]\ncolor = \"plum\"\n", "ms/.macrospace/config.toml")
    #expect(try open().config.colorProblem != nil)
    try write(header + "[macroscope]\ncolor = \"pink\"\n", "ms/.macrospace/config.local.toml")
    let config = try open().config
    #expect(config.colorProblem == nil)
    #expect(config.color == .named(.pink))
  }

  @Test func otherProgramsSectionsAreLeftAlone() throws {
    try write(
      header + "exclude = ['x']\n\n[macroharness]\nwatcher-grace = 5\nanything = 'goes'\n",
      "ms/.macrospace/config.toml")
    #expect(try open().config.exclude == ["x"])
  }

  // MARK: What's refused, naming the file

  @Test(arguments: [
    ("", "it needs"),
    ("format = \"fx-macrospace\"\nversion = 1\n", "isn't a macrospace config"),
    ("# just a comment\nshare-port = 1\n", "it needs"),
    ("format = \"fx-macrospace-config\"\nversion = 1\n", "version 1, but"),
    ("format = \"fx-macrospace-config\"\nversion = 3\n", "update FXMacroscope"),
    ("format = \"fx-macrospace-config\"\n", "no `version`"),
    ("version = 2\n", "no `format`"),
    ("format = \"fx-microspace-config\"\nversion = 2\n", "isn't a macrospace config"),
  ])
  func aFileWithoutTheHeaderIsRefusedByName(text: String, says: String) throws {
    try write(header, "ms/.macrospace/config.toml")
    try write(text, "user/macrospace.local.toml")
    do {
      _ = try open()
      Issue.record("opened")
    } catch let error as MacroSpaceFolder.Error {
      guard case .config(let config) = error else {
        Issue.record("not a config error: \(error)")
        return
      }
      #expect(config.file.hasSuffix("user/macrospace.local.toml"), "names the file")
      #expect(config.reason.contains(says), "\(config.reason)")
    }
  }

  @Test func anUnknownKeyInMySectionIsAnError() throws {
    try write(header + "[macroscope]\nshare-prot = 50000\n", "ms/.macrospace/config.toml")
    #expect(throws: MacroSpaceFolder.Error.self) { try open() }
  }

  @Test(arguments: ["0", "65536", "'50000'", "true"])
  func aSharePortThatIsntAPortIsAnError(value: String) throws {
    try write(header + "[macroscope]\nshare-port = \(value)\n", "ms/.macrospace/config.toml")
    #expect(throws: MacroSpaceFolder.Error.self) { try open() }
  }

  @Test func anExcludeThatIsntAListIsAnError() throws {
    try write(header + "exclude = 'x'\n", "ms/.macrospace/config.toml")
    #expect(throws: MacroSpaceFolder.Error.self) { try open() }
  }
}
