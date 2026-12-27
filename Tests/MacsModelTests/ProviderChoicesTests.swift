import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// The Provider menu's choices (macs-4), read from MICA's `microspace.toml` and
/// `microspace.local.toml`: providers and shorthands apart, a provider's models skipped,
/// and the default from `[inference] provider`, the local file's winning.
@Suite struct ProviderChoicesTests {
  let shared = """
    [inference]
    provider = "anthropic"

    [inference.providers.anthropic]
    kind = "anthropic"

    [inference.providers.anthropic.models.opus]
    id = "claude-opus"

    [inference.providers.claude-code]
    kind = "claude-code"

    [inference.providers.claude-code-sonnet]
    provider = "claude-code"
    model = "sonnet"
    """

  @Test func providersAndShorthandsAreToldApartAndModelsSkipped() {
    let choices = ProviderChoices.parse([shared])
    #expect(choices.providers == ["anthropic", "claude-code"])
    #expect(choices.shorthands == ["claude-code-sonnet"])
    #expect(choices.defaultName == "anthropic")
  }

  @Test func theLocalFilesDefaultWinsAndItsTablesMerge() {
    let local = """
      [inference]
      provider = "claude-code-sonnet"

      [inference.providers.local-llm]
      kind = "openai"

      [inference.providers.claude-code]
      timeout = 30
      """
    let choices = ProviderChoices.parse([shared, local])
    #expect(choices.providers == ["anthropic", "claude-code", "local-llm"])
    #expect(choices.shorthands == ["claude-code-sonnet"])
    #expect(choices.defaultName == "claude-code-sonnet")
  }

  @Test func noFilesNoChoices() throws {
    let scratch = try ScratchDir()
    let choices = ProviderChoices.read(userDirectory: scratch.url)
    #expect(choices.providers.isEmpty && choices.shorthands.isEmpty && choices.defaultName == nil)
  }

  @Test func theFilesAreReadFromTheUserDirectory() throws {
    let scratch = try ScratchDir()
    try shared.write(
      to: scratch.url.appending(path: "microspace.toml"), atomically: true, encoding: .utf8)
    #expect(ProviderChoices.read(userDirectory: scratch.url).defaultName == "anthropic")
  }

  @Test func theMacrospaceFilesComeAfterTheUsers() throws {
    let user = try ScratchDir()
    let space = try ScratchDir()
    let config = space.url.appending(path: ".macrospace", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try shared.write(
      to: user.url.appending(path: "microspace.toml"), atomically: true, encoding: .utf8)
    try "[inference]\nprovider = \"local-llm\"\n".write(
      to: config.appending(path: "microspace.local.toml"), atomically: true, encoding: .utf8)
    let urls = ProviderChoices.urls(userDirectory: user.url, macrospace: space.url)
    #expect(
      urls.map(\.path)
        == [user.url, user.url, config, config].enumerated().map { index, dir in
          dir.appending(path: ProviderChoices.files[index % 2]).path
        })
    let choices = ProviderChoices.read(userDirectory: user.url, macrospace: space.url)
    #expect(choices.defaultName == "local-llm")
    #expect(ProviderChoices.read(userDirectory: user.url).defaultName == "anthropic")
  }

  @Test func theRadioRowsListProvidersThenShorthandsWithTheDefaultChosen() {
    let choices = ProviderChoices.parse([shared])
    #expect(
      choices.rows(.global) == [
        .init(name: "anthropic", isShorthand: false, isChosen: true, followsDivider: false),
        .init(name: "claude-code", isShorthand: false, isChosen: false, followsDivider: false),
        .init(name: "claude-code-sonnet", isShorthand: true, isChosen: false, followsDivider: true),
      ])
  }

  @Test func noDividerWhenThereAreOnlyShorthands() {
    let choices = ProviderChoices(shorthands: ["a", "b"], defaultName: "b", globalName: "b")
    #expect(choices.rows(.global).map(\.followsDivider) == [false, false])
    #expect(choices.rows(.global).map(\.isChosen) == [false, true])
  }

  @Test func theChosenRowRunsNothing() {
    let choices = ProviderChoices.parse([shared])
    let rows = choices.rows(.global)
    #expect(choices.action(rows[0], .global) == nil)
    #expect(choices.action(rows[2], .global) == .set("claude-code-sonnet"))
    #expect(ProviderChoices(providers: ["x"]).action(ProviderChoices(providers: ["x"]).rows(.global)[0], .global) == .set("x"))
  }

  /// 150511: the user's default is the global one, the macrospace's files' its own, and the
  /// merged one (`defaultName`) is the macrospace's when it sets one.
  @Test func theLevelsAreToldApart() {
    let both = ProviderChoices.parse(
      [shared], macrospace: [(file: "microspace.local.toml", text: "[inference]\nprovider = \"claude-code\"\n")])
    #expect(both.globalName == "anthropic")
    #expect(both.macrospaceName == "claude-code")
    #expect(both.macrospaceFile == "microspace.local.toml")
    #expect(both.defaultName == "claude-code")
    let global = ProviderChoices.parse([shared])
    #expect(global.globalName == "anthropic" && global.macrospaceName == nil && global.macrospaceFile == nil)
    let space = ProviderChoices.parse([], macrospace: [(file: "microspace.toml", text: "[inference]\nprovider = \"x\"\n")])
    #expect(space.globalName == nil && space.macrospaceName == "x" && space.macrospaceFile == "microspace.toml")
    #expect(ProviderChoices.parse([]) == ProviderChoices())
  }

  @Test func eachListTicksItsOwnLevel() {
    let both = ProviderChoices.parse(
      [shared], macrospace: [(file: "microspace.local.toml", text: "[inference]\nprovider = \"claude-code\"\n")])
    #expect(both.rows(.global).filter(\.isChosen).map(\.name) == ["anthropic"])
    let rows = both.rows(.macrospace)
    #expect(rows.first?.isFollowGlobal == true && rows.first?.isChosen == false)
    #expect(rows.filter(\.isChosen).map(\.name) == ["claude-code"])
    #expect(both.action(rows[0], .macrospace) == .unset, "the global row clears the macrospace's own")
    #expect(both.action(rows[1], .macrospace) == .set("anthropic"))
    #expect(both.action(rows[2], .macrospace) == nil, "the chosen row runs nothing")
  }

  @Test func aMacrospaceThatSetsNoneFollowsTheGlobalRow() {
    let choices = ProviderChoices.parse([shared])
    let rows = choices.rows(.macrospace)
    #expect(rows.first?.isFollowGlobal == true && rows.first?.isChosen == true)
    #expect(rows.dropFirst().allSatisfy { !$0.isChosen })
    #expect(choices.action(rows[0], .macrospace) == nil)
    #expect(choices.rows(.global).allSatisfy { !$0.isFollowGlobal })
  }

  @Test func theMacrospaceFilesAreReadWithTheirNames() throws {
    let user = try ScratchDir()
    let space = try ScratchDir()
    let config = space.url.appending(path: ".macrospace", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try shared.write(to: user.url.appending(path: "microspace.toml"), atomically: true, encoding: .utf8)
    try "[inference]\nprovider = \"local-llm\"\n".write(
      to: config.appending(path: "microspace.local.toml"), atomically: true, encoding: .utf8)
    let choices = ProviderChoices.read(userDirectory: user.url, macrospace: space.url)
    #expect(choices.globalName == "anthropic")
    #expect(choices.macrospaceName == "local-llm")
    #expect(choices.macrospaceFile == "microspace.local.toml", "not the user's file of the same name")
  }

  @Test func theCommandQuotesTheName() {
    #expect(
      ProviderChoices.setDefaultCommand("claude-code-sonnet")
        == "fx-microharness --set-default-provider 'claude-code-sonnet'")
  }

  /// 150511, cause 1: the macrospace level names its root; the user level names none.
  @Test func theLevelsNameTheirMacrospace() {
    let root = URL(filePath: "/tmp/my space")
    #expect(
      ProviderChoices.setDefaultCommand("anthropic", macrospace: root)
        == "fx-microharness --set-default-provider 'anthropic' --macrospace '/tmp/my space'")
    #expect(
      ProviderChoices.unsetDefaultCommand(macrospace: root)
        == "fx-microharness --unset-default-provider --macrospace '/tmp/my space'")
    #expect(ProviderChoices.unsetDefaultCommand() == "fx-microharness --unset-default-provider")
  }
}
