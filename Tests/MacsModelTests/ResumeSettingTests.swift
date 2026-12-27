import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// `[macroharness] resume = "auto" | "ask" | "off"` (fx-agents-arch's
/// `docs/resume-after-relaunch-design.md`): read from the macrospace's config layers, the
/// writer it used (`ConfigTextEdit`, now the editor-context migration's) leaving every other
/// line alone, and the once-as-`ask` variable the harness is started with when Option is held.
extension ResumeSetting {
  /// `existing` with `[macroharness] resume` set to `setting`, as the app once wrote it.
  fileprivate static func configText(_ existing: String?, setting: ResumeSetting) -> String {
    ConfigTextEdit.set(existing, table: table, key: key, value: "\"\(setting.rawValue)\"")
  }
}

struct ResumeSettingTests {
  let scratch: ScratchDir
  let header = "format  = \"fx-macrospace-config\"\nversion = 2\n"

  init() throws { scratch = try ScratchDir() }

  private var user: URL { scratch.url.appendingPathComponent("user") }
  private var root: URL { scratch.url.appendingPathComponent("ms") }

  private func write(_ text: String, _ name: String) throws {
    let url = scratch.url.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  /// The setting the files make, the narrowest winning; the standard one when none sets it;
  /// nil when a file won't read or the narrowest holds a value macs doesn't know.
  private func current() -> ResumeSetting? {
    let files = MacroSpaceConfig.files(userDirectory: user, macrospace: root)
    guard let config = try? MacroSpaceConfig.load(files: files), !config.resumeUnrecognised
    else { return nil }
    return config.resume ?? ResumeSetting.standard
  }

  // MARK: Reading

  @Test func theDefaultIsAuto() throws {
    try write(header, "ms/.macrospace/config.toml")
    #expect(ResumeSetting.standard == .auto)
    #expect(current() == .auto, "no file sets it")
    #expect(try MacroSpaceFolder.open(root, userDirectory: user).config.resume == nil)
  }

  @Test(arguments: ResumeSetting.allCases)
  func eachValueIsRead(setting: ResumeSetting) throws {
    try write(
      header + "\n[macroharness]\nresume = \"\(setting.rawValue)\"\n", "ms/.macrospace/config.toml")
    #expect(try MacroSpaceFolder.open(root, userDirectory: user).config.resume == setting)
    #expect(current() == setting)
  }

  @Test func theNarrowestFileWins() throws {
    try write(header + "\n[macroharness]\nresume = \"off\"\n", "user/macrospace.toml")
    try write(header, "ms/.macrospace/config.toml")
    #expect(current() == .off)
    try write(header + "\n[macroharness]\nresume = \"ask\"\n", "ms/.macrospace/config.local.toml")
    #expect(current() == .ask, "this Mac's own file, over the user's")
  }

  @Test func theHarnessesOtherKeysAreItsOwn() throws {
    try write(
      header + "\n[macroharness]\nwatcher-grace = 5\nresume = \"ask\"\nanything = 'goes'\n",
      "ms/.macrospace/config.toml")
    #expect(current() == .ask)
  }

  @Test(arguments: ["\"sometimes\"", "true", "1", "\"\""])
  func aValueThatIsNotASettingIsNoErrorAndShowsNoChoice(value: String) throws {
    // The key is the harness's, which checks its own value; the other keys still load.
    try write(
      header + "exclude = ['x']\n\n[macroharness]\nresume = \(value)\n\n[macroscope]\nshare-port = 50000\n",
      "ms/.macrospace/config.toml")
    let config = try MacroSpaceFolder.open(root, userDirectory: user).config
    #expect(config.resume == nil)
    #expect(config.resumeUnrecognised)
    #expect(config.exclude == ["x"], "the rest of the file is read")
    #expect(config.sharePort == 50000)
    #expect(current() == nil, "no checkmark")
  }

  @Test func aLaterFileWithAKnownValueMakesTheChoiceAgain() throws {
    try write(header + "\n[macroharness]\nresume = \"sometimes\"\n", "ms/.macrospace/config.toml")
    try write(header + "\n[macroharness]\nresume = \"off\"\n", "ms/.macrospace/config.local.toml")
    #expect(current() == .off)
  }

  @Test func aLaterFileWithAnUnknownValueHidesTheChoice() throws {
    try write(header + "\n[macroharness]\nresume = \"off\"\n", "ms/.macrospace/config.toml")
    try write(header + "\n[macroharness]\nresume = \"later\"\n", "ms/.macrospace/config.local.toml")
    #expect(current() == nil)
  }

  @Test func aTableHeaderWithSpacesAndADottedKeyAreRead() throws {
    try write(header + "\n[ macroharness ]\nresume = \"ask\" # why\n", "ms/.macrospace/config.toml")
    #expect(current() == .ask)
    try write(header + "macroharness.resume = \"off\"\n", "ms/.macrospace/config.toml")
    #expect(current() == .off)
  }

  @Test func aFileWithWindowsLineEndingsIsRead() throws {
    try write(
      "format  = \"fx-macrospace-config\"\r\nversion = 2\r\n\r\n[macroharness]\r\nresume = \"ask\"\r\n",
      "ms/.macrospace/config.toml")
    #expect(current() == .ask)
  }

  // MARK: Writing

  @Test func writingMakesTheFileWhenThereIsNone() throws {
    let text = ResumeSetting.configText(nil, setting: .ask)
    #expect(text.contains("[macroharness]\nresume = \"ask\"\n"))
    #expect(text.contains("fx-macrospace-config"), "with the header every config file needs")
    try write(header, "ms/.macrospace/config.toml")
    try write(text, "ms/.macrospace/config.local.toml")
    #expect(current() == .ask, "and it reads back")
  }

  @Test func writingReplacesTheLine() {
    let text = ResumeSetting.configText(
      header + "\n[macroharness]\nresume = \"auto\"\nwatcher-grace = 5\n", setting: .off)
    #expect(text == header + "\n[macroharness]\nresume = \"off\"\nwatcher-grace = 5\n")
  }

  @Test func writingAddsTheKeyToTheTable() {
    let text = ResumeSetting.configText(
      header + "\n[macroharness]\nwatcher-grace = 5\n\n[macroscope]\nshare-port = 50000\n",
      setting: .ask)
    #expect(
      text
        == header
        + "\n[macroharness]\nresume = \"ask\"\nwatcher-grace = 5\n\n[macroscope]\nshare-port = 50000\n")
  }

  @Test func writingAddsTheTableAtTheEnd() {
    let text = ResumeSetting.configText(
      header + "exclude = ['x']\n\n[macroscope]\nshare-port = 50000\n", setting: .off)
    #expect(
      text
        == header
        + "exclude = ['x']\n\n[macroscope]\nshare-port = 50000\n\n[macroharness]\nresume = \"off\"\n")
  }

  @Test func writingKeepsAKeyOfAnotherTableWithTheSameName() {
    let text = ResumeSetting.configText(
      header + "\n[macroscope]\nresume = 'x'\n\n[macroharness]\nresume = \"auto\"\n", setting: .ask)
    #expect(text.contains("[macroscope]\nresume = 'x'\n"), "the other table's line stands")
    #expect(text.contains("[macroharness]\nresume = \"ask\"\n"))
  }

  @Test func writingIgnoresACommentedKey() {
    let text = ResumeSetting.configText(
      header + "\n[macroharness]\n# resume = \"off\"\n", setting: .ask)
    #expect(text == header + "\n[macroharness]\nresume = \"ask\"\n# resume = \"off\"\n")
  }

  @Test func writingKeepsACommentOnTheLine() {
    let text = ResumeSetting.configText(
      header + "\n[macroharness]\nresume = \"auto\"  # the default\n", setting: .off)
    #expect(text == header + "\n[macroharness]\nresume = \"off\" # the default\n")
  }

  @Test func writingFindsATableHeaderAsTheReaderDoes() throws {
    let spaced = ResumeSetting.configText(
      header + "\n[ macroharness ]\nresume = \"auto\"\n", setting: .ask)
    #expect(spaced == header + "\n[ macroharness ]\nresume = \"ask\"\n", "one table, not two")

    let commented = ResumeSetting.configText(
      header + "\n[macroharness] # mine\nwatcher-grace = 5\n", setting: .ask)
    #expect(commented == header + "\n[macroharness] # mine\nresume = \"ask\"\nwatcher-grace = 5\n")
  }

  @Test func writingKeepsACarriageReturnFileOneTable() throws {
    let crlf = "format  = \"fx-macrospace-config\"\r\nversion = 2\r\n\r\n[macroharness]\r\nresume = \"auto\"\r\n"
    let replaced = ResumeSetting.configText(crlf, setting: .off)
    #expect(replaced == crlf.replacingOccurrences(of: "\"auto\"", with: "\"off\""))
    #expect(replaced.components(separatedBy: "[macroharness]").count == 2)

    let bare = "format  = \"fx-macrospace-config\"\r\nversion = 2\r\n\r\n[macroharness]\r\n"
    let added = ResumeSetting.configText(bare, setting: .ask)
    #expect(added.components(separatedBy: "[macroharness]").count == 2, "not a second table")
    #expect(added.hasSuffix("[macroharness]\r\nresume = \"ask\"\r\n"))
  }

  @Test func writingNeverTakesAListsLaterLineForAHeader() {
    let text = ResumeSetting.configText(
      header + "exclude = [\n  \"a\",\n  [macroharness]\n]\n", setting: .ask)
    #expect(text == header + "exclude = [\n  \"a\",\n  [macroharness]\n]\n\n[macroharness]\nresume = \"ask\"\n")
  }

  @Test func writingReplacesADottedKeyAtTheTopLevel() throws {
    let text = ResumeSetting.configText(header + "macroharness.resume = \"auto\"\n", setting: .off)
    #expect(text == header + "macroharness.resume = \"off\"\n", "no second definition")
  }

  @Test(arguments: ResumeSetting.allCases)
  func whatIsWrittenIsRead(setting: ResumeSetting) throws {
    let once = ResumeSetting.configText(
      header + "\n[macroharness]\nresume = \"auto\"\n", setting: setting)
    let text = ResumeSetting.configText(once, setting: setting)
    try write(text, "ms/.macrospace/config.toml")
    #expect(current() == setting)
    #expect(text.components(separatedBy: "resume =").count == 2, "once, not twice")
  }

  // MARK: Option held: this once, as ask

  @Test func theOnceOptionIsOnlyOnTheCommandLineWhenAsked() {
    let plain = LaunchCommand.macroHarness(root: root, inheriting: [:])
    #expect(
      plain.arguments == ["-l", "-i", "-c", #"exec fx-macroharness --root "$1""#, "zsh", root.path])

    let once = LaunchCommand.macroHarness(root: root, resumeOnce: .ask, inheriting: [:])
    #expect(
      once.arguments == [
        "-l", "-i", "-c", #"exec fx-macroharness --root "$1" --resume "$2""#, "zsh", root.path,
        "ask",
      ])
    #expect(once.environment["FX_MACROHARNESS_RESUME"] == nil, "the old variable is gone")
  }

  @Test func theOldVariableInTheParentIsNotPassedOn() {
    let command = LaunchCommand.macroHarness(
      root: root, inheriting: ["FX_MACROHARNESS_RESUME": "off"])
    #expect(command.environment["FX_MACROHARNESS_RESUME"] == nil)
  }
}
