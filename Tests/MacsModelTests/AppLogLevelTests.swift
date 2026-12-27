import FXLog
import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// The level FXMacroscope logs at (macs-19): the flag, then `FX_LOG_LEVEL`, then the
/// user's `[macroscope] log-level`, then info; blank is unset, an unknown word an error.
struct AppLogLevelTests {
  let scratch: ScratchDir
  let header = "format  = \"fx-macrospace-config\"\nversion = 2\n"

  init() throws { scratch = try ScratchDir() }

  private var user: URL { scratch.url.appendingPathComponent("user") }

  private func write(_ text: String, _ name: String) throws {
    let url = scratch.url.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  private func level(
    _ arguments: [String] = [], env: String? = nil, config: String? = nil
  ) throws -> LogLevel {
    try AppLogLevel.resolve(
      arguments: ["fx-macroscope"] + arguments,
      environment: env.map { [AppLogLevel.environmentKey: $0] } ?? [:], config: config)
  }

  @Test func nothingSetIsInfo() throws {
    #expect(try level() == .info)
  }

  @Test func theFlagBeatsTheEnvironmentWhichBeatsTheConfig() throws {
    #expect(try level(["--log-level", "trace"], env: "debug", config: "error") == .trace)
    #expect(try level(["--log-level=warning"], env: "debug", config: "error") == .warning)
    #expect(try level(env: "debug", config: "error") == .debug)
    #expect(try level(config: "error") == .error)
  }

  @Test func aBlankValueIsUnset() throws {
    #expect(try level(["--log-level", " "], env: "", config: "critical") == .critical)
    #expect(try level(["--log-level="], env: "debug") == .debug)
    #expect(try level(config: "  ") == .info)
  }

  @Test func anUnknownLevelIsAnErrorNamingIt() {
    let fromFlag = #expect(throws: UnknownLogLevel.self) { try level(["--log-level", "loud"]) }
    let fromEnvironment = #expect(throws: UnknownLogLevel.self) { try level(env: "loud") }
    let fromConfig = #expect(throws: UnknownLogLevel.self) { try level(config: "loud") }
    for error in [fromFlag, fromEnvironment, fromConfig] {
      #expect(error?.value == "loud")
      #expect(error?.description.contains("`loud`") == true)
    }
  }

  @Test func theFlagWithNoLevelIsAnError() {
    #expect(throws: AppLogLevel.MissingLogLevel()) { try level(["--log-level"]) }
  }

  @Test func otherArgumentsAreLeftAlone() throws {
    #expect(try level(["-NSDocumentRevisionsDebugMode", "YES", "--check-data"]) == .info)
  }

  @Test func theConfigIsTheUsersAndTheNarrowerFileWins() throws {
    #expect(AppLogLevel.configValue(userDirectory: user) == nil, "no file")
    try write(header + "[macroscope]\nlog-level = \"debug\"\n", "user/macrospace.toml")
    #expect(AppLogLevel.configValue(userDirectory: user) == "debug")
    try write(header + "[macroscope]\nlog-level = \"warning\"\n", "user/macrospace.local.toml")
    #expect(AppLogLevel.configValue(userDirectory: user) == "warning")
  }

  @Test func aBlankKeyLeavesTheBroaderFilesLevel() throws {
    try write(header + "[macroscope]\nlog-level = \"debug\"\n", "user/macrospace.toml")
    try write(header + "[macroscope]\nlog-level = \"\"\n", "user/macrospace.local.toml")
    #expect(AppLogLevel.configValue(userDirectory: user) == "debug")
  }

  @Test func aMacrospacesKeyIsNoErrorAndNotTheAppsLevel() throws {
    let root = scratch.url.appendingPathComponent("ms")
    try write(header + "[macroscope]\nlog-level = \"trace\"\n", "ms/.macrospace/config.toml")
    let folder = try MacroSpaceFolder.open(root, userDirectory: user)
    #expect(folder.config.logLevel == "trace")
    #expect(AppLogLevel.configValue(userDirectory: user) == nil)
  }

  @Test func aLevelThatIsntAStringIsAnError() throws {
    try write(header + "[macroscope]\nlog-level = 3\n", "user/macrospace.toml")
    let files = MacroSpaceConfig.files(userDirectory: user, macrospace: nil)
    #expect(throws: MacroSpaceConfig.Error.self) { try MacroSpaceConfig.load(files: files) }
  }
}
