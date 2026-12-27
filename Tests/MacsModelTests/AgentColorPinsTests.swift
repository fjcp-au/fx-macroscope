import Foundation
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import MacsModel

/// 073538: `[macroscope.agent-colors]`, the agent's start stamp to a palette name.
struct AgentColorPinsTests {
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

  private func config() throws -> MacroSpaceConfig {
    try MacroSpaceFolder.open(root, userDirectory: user).config
  }

  @Test func noTableMeansNoPins() throws {
    try write(header, "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColors.isEmpty)
    #expect(config.agentColorProblems.isEmpty)
  }

  @Test func theTablePinsStampsToNames() throws {
    try write(
      header + "[macroscope]\ncolor = \"teal\"\n\n[macroscope.agent-colors]\n"
        + "\"2026-12-11-133719+0800\" = \"vermilion\"\n\"2026-12-07-160000+0800\" = \"cream\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColors["2026-12-11-133719+0800"] == .vermilion)
    #expect(config.agentColors["2026-12-07-160000+0800"] == .cream, "extras are allowed by pin")
    #expect(config.color == .named(.teal), "the window colour is unaffected")
    #expect(config.agentColorProblems.isEmpty)
  }

  @Test func aNarrowerFileOverridesKeyByKey() throws {
    try write(
      header + "[macroscope.agent-colors]\n\"a\" = \"navy\"\n\"b\" = \"steel\"\n",
      "ms/.macrospace/config.toml")
    try write(
      header + "[macroscope.agent-colors]\n\"b\" = \"ink\"\n", "ms/.macrospace/config.local.toml")
    let config = try config()
    #expect(config.agentColors["a"] == .navy)
    #expect(config.agentColors["b"] == .ink)
  }

  @Test func aBadPinIsIgnoredWithAWarningAndTheRestRead() throws {
    try write(
      header + "[macroscope]\nshare-port = 50000\n\n[macroscope.agent-colors]\n"
        + "\"a\" = \"plum\"\n\"b\" = 3\n\"c\" = \"violet\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColors == ["c": .violet])
    #expect(config.agentColorProblems.count == 2)
    #expect(config.agentColorProblems.allSatisfy { $0.contains("agent-colors") })
    #expect(config.sharePort == 50000, "the macrospace still opens")
  }

  @Test func aNarrowerGoodPinReplacesABadOnesWarning() throws {
    try write(header + "[macroscope.agent-colors]\n\"a\" = \"plum\"\n", "ms/.macrospace/config.toml")
    try write(header + "[macroscope.agent-colors]\n\"a\" = \"navy\"\n", "ms/.macrospace/config.local.toml")
    let config = try config()
    #expect(config.agentColors["a"] == .navy)
    #expect(config.agentColorProblems.isEmpty)
  }

  @Test func aBadNarrowerPinKeepsTheBroaderGoodOne() throws {
    try write(header + "[macroscope.agent-colors]\n\"a\" = \"navy\"\n", "ms/.macrospace/config.toml")
    try write(header + "[macroscope.agent-colors]\n\"a\" = \"plum\"\n", "ms/.macrospace/config.local.toml")
    let config = try config()
    #expect(config.agentColors["a"] == .navy)
    #expect(config.agentColorProblems.count == 1)
  }

  @Test func onlyThePalettesNamesPin() throws {
    try write(
      header + "[macroscope.agent-colors]\n\"a\" = \"teal\"\n\"b\" = \"magenta\"\n\"c\" = \"ink\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColors == ["b": .magenta, "c": .ink], "a system name is no pin")
    #expect(config.agentColorProblems.count == 1)
  }

  @Test func theTableIsNoUnknownKeyOfMacroscope() throws {
    try write(
      header + "[macroscope]\ncolor = \"teal\"\n[macroscope.agent-colors]\n\"a\" = \"navy\"\n",
      "ms/.macrospace/config.toml")
    _ = try config()
  }

  // MARK: none and the default (144913)

  private func pin(_ stamp: String, _ config: MacroSpaceConfig) -> WindowColor.Name?? {
    config.agentColors[stamp]
  }

  @Test func aNonePinIsNoColorAndNoProblem() throws {
    try write(
      header + "[macroscope.agent-colors]\n\"a\" = \" None \"\n\"b\" = \"navy\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    let none: WindowColor.Name?? = .some(nil)
    #expect(pin("a", config) == none, "none, in any case and with spaces, is a pin of no colour")
    #expect(pin("b", config) == .some(.navy))
    #expect(config.agentColorProblems.isEmpty)
  }

  @Test func aNarrowerNonePinOverridesAColour() throws {
    try write(header + "[macroscope.agent-colors]\n\"a\" = \"navy\"\n", "ms/.macrospace/config.toml")
    try write(
      header + "[macroscope.agent-colors]\n\"a\" = \"none\"\n", "ms/.macrospace/config.local.toml")
    let none: WindowColor.Name?? = .some(nil)
    let config = try config()
    #expect(pin("a", config) == none)
  }

  @Test func aHexOrSystemPinStillIsNoPin() throws {
    try write(
      header + "[macroscope.agent-colors]\n\"a\" = \"#112233\"\n\"b\" = \"teal\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColors.isEmpty)
    #expect(config.agentColorProblems.count == 2)
  }

  @Test func theDefaultIsAutoWhenUnset() throws {
    try write(header, "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColorDefault == .auto)
    #expect(config.agentColorDefaultProblem == nil)
  }

  @Test func theDefaultKeyTakesNoneAndAuto() throws {
    try write(header + "[macroscope]\nagent-color-default = \"None\"\n", "ms/.macrospace/config.toml")
    let first = try config()
    #expect(first.agentColorDefault == .none)
    try write(
      header + "[macroscope]\nagent-color-default = \"auto\"\n", "ms/.macrospace/config.local.toml")
    let second = try config()
    #expect(second.agentColorDefault == .auto, "the narrower file wins")
  }

  @Test func theDefaultInTheUserFileReachesTheMacrospace() throws {
    try write(header + "[macroscope]\nagent-color-default = \"none\"\n", "user/macrospace.toml")
    try write(header, "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColorDefault == .none)
  }

  @Test func aBadDefaultIsAWarningAndAuto() throws {
    try write(
      header + "[macroscope]\nshare-port = 50000\nagent-color-default = \"navy\"\n",
      "ms/.macrospace/config.toml")
    let config = try config()
    #expect(config.agentColorDefault == .auto)
    let problem = config.agentColorDefaultProblem
    #expect(problem?.contains("agent-color-default") == true)
    #expect(config.sharePort == 50000, "the macrospace still opens")
  }
}
