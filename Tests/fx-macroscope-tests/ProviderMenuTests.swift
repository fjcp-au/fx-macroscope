import AppKit
import MacroHarness
import MacsSharedCore
import Testing
import os

@testable import fx_macroscope
import MacsModel
import MacsTestSupport

/// The default provider's runner (macs-4, 150511): the probe, the commands each level runs,
/// the directory they run in, and the window the report goes to.
@MainActor
@Suite struct ProviderMenuTests {
  func owner(_ files: [String: String]) throws -> (ProviderMenuOwner, ScratchDir) {
    let scratch = try ScratchDir()
    for (name, text) in files {
      try text.write(to: scratch.url.appending(path: name), atomically: true, encoding: .utf8)
    }
    let owner = ProviderMenuOwner(manager: nil)
    owner.userDirectory = scratch.url
    return (owner, scratch)
  }

  static let twoProviders = [
    "microspace.toml": """
      [inference.providers.anthropic]
      kind = "anthropic"
      """,
  ]

  @Test func anOlderHarnessLeavesTheListsOff() async throws {
    let (owner, scratch) = try owner(Self.twoProviders)
    _ = scratch
    #expect(owner.canSetDefault == false, "off before the probe answers")
    owner.help = { "usage: fx-microharness [--start-window] [--set-default-provider NAME]" }
    await owner.probe()
    #expect(owner.canSetDefault == false, "the old flag alone doesn't know the levels")
  }

  @Test func aHarnessInstalledMeanwhileTurnsThePicksOnAtTheNextMinute() async throws {
    let (owner, scratch) = try owner(Self.twoProviders)
    _ = scratch
    var clock = Date(timeIntervalSince1970: 1_000_000)
    owner.now = { clock }
    let asked = OSAllocatedUnfairLock(initialState: 0)
    let newer = OSAllocatedUnfairLock(initialState: false)
    owner.help = {
      asked.withLock { $0 += 1 }
      return newer.withLock { $0 } ? "--unset-default-provider" : "usage: fx-microharness"
    }
    await owner.probe()
    newer.withLock { $0 = true }
    clock += 30
    await owner.reprobeIfStale()
    #expect(asked.withLock { $0 } == 1, "not again within the minute")
    #expect(owner.canSetDefault == false)
    clock += 30
    await owner.reprobeIfStale()
    #expect(asked.withLock { $0 } == 2)
    #expect(owner.canSetDefault, "the newer harness is found")
    clock += 120
    await owner.reprobeIfStale()
    #expect(asked.withLock { $0 } == 2, "on: no more probes")
  }

  @Test func theProbeLooksForTheFlag() {
    #expect(ProviderMenuOwner.offersSetDefault(help: "--unset-default-provider [--macrospace DIR]"))
    #expect(!ProviderMenuOwner.offersSetDefault(help: ""))
    #expect(!ProviderMenuOwner.offersSetDefault(help: "--set-default-provider <NAME>"))
  }

  /// Runs one default-provider command and returns what the runner was given.
  private func ran(
    _ level: ProviderChoices.Level, name: String?, root: URL?, window: AppModel? = nil
  ) async throws -> (command: String, directory: URL) {
    let (owner, scratch) = try owner([:])
    _ = scratch
    let seen = OSAllocatedUnfairLock<[(String, URL)]>(initialState: [])
    owner.run = { command, directory in
      seen.withLock { $0.append((command, directory)) }
      return ProviderMenuOwner.Report(output: "default provider: anthropic", succeeded: true)
    }
    await owner.setDefault(name, level: level, root: root, window: window)
    #expect(owner.running == false)
    let all = seen.withLock { $0 }
    #expect(all.count == 1)
    return (all[0].0, all[0].1)
  }

  @Test func theGlobalLevelNamesNoMacrospaceButRunsInTheWindowsRoot() async throws {
    let root = URL(filePath: "/tmp/ms-a")
    let result = try await ran(.global, name: "anthropic", root: root)
    #expect(result.command == "fx-microharness --set-default-provider 'anthropic'")
    #expect(result.directory == root, "the working directory, so the harness has one")
  }

  @Test func theMacrospaceLevelNamesItsRootAndRunsThere() async throws {
    let root = URL(filePath: "/tmp/ms-a")
    let result = try await ran(.macrospace, name: "anthropic", root: root)
    #expect(result.command == "fx-microharness --set-default-provider 'anthropic' --macrospace '/tmp/ms-a'")
    #expect(result.directory == root)
    let unset = try await ran(.macrospace, name: nil, root: root)
    #expect(unset.command == "fx-microharness --unset-default-provider --macrospace '/tmp/ms-a'")
  }

  @Test func aMacrospaceClickWithNoRootRunsNothing() async throws {
    let (owner, _) = try owner([:])
    let seen = OSAllocatedUnfairLock<Int>(initialState: 0)
    owner.run = { _, _ in
      seen.withLock { $0 += 1 }
      return ProviderMenuOwner.Report(output: "", succeeded: true)
    }
    await owner.setDefault("anthropic", level: .macrospace, root: nil, window: nil)
    await owner.setDefault(nil, level: .macrospace, root: nil, window: nil)
    #expect(seen.withLock { $0 } == 0, "never the global level instead")
    #expect(owner.running == false)
  }

  @Test func aWindowWithNoMacrospaceRunsInTheUserConfig() async throws {
    let (owner, scratch) = try owner([:])
    let seen = OSAllocatedUnfairLock<[URL]>(initialState: [])
    owner.run = { _, directory in
      seen.withLock { $0.append(directory) }
      return ProviderMenuOwner.Report(output: "", succeeded: true)
    }
    await owner.setDefault("anthropic", level: .global, root: nil, window: nil)
    #expect(seen.withLock { $0 } == [scratch.url])
  }

  @Test func theReportsAlertGoesToTheWindowThatAsked() async throws {
    let asking = AppModel(factory: FakeSessionPaneFactory())
    let other = AppModel(factory: FakeSessionPaneFactory())
    _ = try await ran(.global, name: "anthropic", root: nil, window: asking)
    #expect(asking.alert?.title == "Global default provider: anthropic")
    #expect(asking.alert?.message == "default provider: anthropic")
    #expect(other.alert == nil)
  }
}

/// The chain steps joined as scopekit joins them: `a  ›  b`.
private func chain(_ steps: String...) -> String {
  steps.joined(separator: StatusChain.separator)
}

/// The composer's chain (macs-4; in this order since 051920; as a chain since 142724; the label
/// and the account in brackets since 085024): label (account) › tier (model), the account only
/// for Claude Code. The context and the cache are the status block's own parts, not words in it.
@Suite struct TranscriptStatusTests {
  @Test func thePartsJoinAndTheMissingOnesDrop() {
    #expect(TranscriptStatus.trail(provider: "anthropic", account: nil, tier: "Max") == chain("anthropic", "Max"))
    #expect(TranscriptStatus.trail(provider: "anthropic", account: nil, tier: nil) == "anthropic")
    #expect(TranscriptStatus.trail(provider: nil, account: nil, tier: "") == nil)
    #expect(TranscriptStatus.trail(provider: nil, account: nil, tier: nil) == nil)
  }

  /// 085024: label (account) › tier (model), the human's own example first.
  @Test func theChainRunsLabelAccountTierAndModel() {
    #expect(
      TranscriptStatus.trail(
        provider: "claude-code", account: "anthropic2", tier: "large", model: "claude-opus-5-5")
        == chain("claude-code (anthropic2)", "large (opus-5-5)"))
    #expect(
      TranscriptStatus.trail(
        provider: "claude-code-opus", account: "anthropic2", tier: "large", model: "claude-opus-5-5")
        == chain("claude-code-opus (anthropic2)", "large (opus-5-5)"), "the label as it is")
    #expect(
      TranscriptStatus.trail(provider: "Claude-Code", account: "work", tier: nil) == "claude-code (work)",
      "lower case")
    #expect(TranscriptStatus.trail(provider: "anthropic", account: nil, tier: nil, model: "opus") == chain("anthropic", "opus"))
    #expect(TranscriptStatus.trail(provider: "local-llm", account: nil, tier: "small") == chain("local-llm", "small"))
    #expect(TranscriptStatus.trail(provider: nil, account: "work", tier: "small") == "small", "no account without a provider")
    #expect(TranscriptStatus.trail(provider: "", account: nil, tier: "", model: "") == nil)
  }

  /// 142724: the model as the config names it, lowercase, with `claude-` dropped; no friendly
  /// name, and a dated id or another vendor's as it is.
  @Test func theModelIsTheIdLowercaseWithoutClaude() {
    let model = { (id: String) in
      TranscriptStatus.trail(provider: nil, account: nil, tier: nil, model: id)
    }
    #expect(model("claude-sonnet-5") == "sonnet-5")
    #expect(model("anthropic/claude-haiku-4-5") == "haiku-4-5", "its last segment")
    #expect(model("claude-opus-4-1-20250805") == "opus-4-1-20250805", "dated")
    #expect(model("Claude-Opus-5-5") == "opus-5-5", "lowercase")
    #expect(model("glm-5p3-flash") == "glm-5p3-flash")
    #expect(model("/") == nil)
    #expect(
      TranscriptStatus.trail(provider: nil, account: nil, tier: "large", model: "") == "large",
      "no model: no brackets")
  }

  /// 051920: the account is Claude Code's alone; any other provider shows none, even when
  /// MICA sends one. The model shows its last `/` segment, never the whole id.
  @Test func onlyClaudeCodeShowsTheAccount() {
    #expect(
      TranscriptStatus.trail(provider: "anthropic", account: "work", tier: "large", model: "claude-opus-5-5")
        == chain("anthropic", "large (opus-5-5)"))
    #expect(
      TranscriptStatus.trail(provider: "anthropic-opus", account: "work", tier: nil, model: "opus")
        == chain("anthropic-opus", "opus"), "not Claude Code")
    #expect(
      TranscriptStatus.trail(
        provider: "fireworks", account: "work", tier: "small",
        model: "accounts/fireworks/models/glm-5p3-flash")
        == chain("fireworks", "small (glm-5p3-flash)"))
    #expect(
      TranscriptStatus.trail(provider: "claude-code", account: "work", tier: nil) == "claude-code (work)",
      "Claude Code by its label")
    #expect(
      TranscriptStatus.trail(provider: "claude-code/opus", account: "work", tier: nil)
        == chain("claude-code (work)", "opus"), "the `/` form")
  }

  /// Item 104006, and an older MICA: the label comes as `claude-code/opus`; its model shows
  /// when MICA sent none. A label with no `/` reads as before.
  @Test func aLabelsModelShowsWhenMICASentNone() {
    #expect(
      TranscriptStatus.trail(provider: "claude-code/opus", account: "anthropic2", tier: "large")
        == chain("claude-code (anthropic2)", "large (opus)"))
    #expect(
      TranscriptStatus.trail(provider: "claude-code/", account: "work", tier: nil) == "claude-code (work)",
      "an empty model: none")
    #expect(
      TranscriptStatus.trail(provider: "claude-code/opus", account: nil, tier: "large", model: "sonnet")
        == chain("claude-code", "large (sonnet)"), "a model given wins over the label's")
    #expect(
      TranscriptStatus.trail(provider: "claude-code-opus", account: "work", tier: nil) == "claude-code-opus (work)",
      "no `/`: as before")
    #expect(
      TranscriptStatus.trail(provider: "/opus", account: "work", tier: "large") == "large (opus)",
      "a label starting with `/`: no provider, so no account")
  }

  /// 163713: the whole label is in the tooltip.
  @Test func theLabelIsInTheTooltip() {
    #expect(TranscriptStatus.labelHelp("claude-code/opus") == "Provider label: claude-code/opus")
    #expect(TranscriptStatus.labelHelp("") == nil)
    #expect(TranscriptStatus.labelHelp(nil) == nil)
  }

  /// An agent that isn't running (054643): what it starts with, in the live chain's form.
  @Test func theStartsWithLineNamesTheProviderTierAndModel() {
    let full = HarnessStartsWith(provider: "claude-code", model: "opus", tier: "large", account: "default")
    #expect(
      TranscriptStatus.startsWith(full) == "Starts on " + chain("claude-code (anthropic1)", "large (opus)"),
      "default is shown as anthropic1")
    #expect(
      TranscriptStatus.startsWith(
        HarnessStartsWith(provider: "anthropic", model: "claude-opus-5-5", tier: "large", account: "work"))
        == "Starts on " + chain("anthropic", "large (opus-5-5)"), "no account but Claude Code's")
    #expect(
      TranscriptStatus.startsWith(HarnessStartsWith(provider: "anthropic", model: "opus"))
        == "Starts on " + chain("anthropic", "opus"))
    #expect(
      TranscriptStatus.startsWith(HarnessStartsWith(provider: "anthropic", tier: "small"))
        == "Starts on " + chain("anthropic", "small"))
    #expect(TranscriptStatus.startsWith(HarnessStartsWith(tier: "large")) == nil, "nothing to say")
    #expect(TranscriptStatus.startsWith(nil) == nil)
  }

  /// The composer's line goes once the agent is awake, even from a MICA that never sends
  /// `provider-changed` (macs-9 review, F2).
  @Test func theComposersStartsOnLineGoesOnceTheAgentIsAwake() {
    let starts = HarnessStartsWith(provider: "anthropic", model: "opus")
    let line = "Starts on " + chain("anthropic", "opus")
    #expect(TranscriptStatus.startsWith(starts, asleep: true, provider: nil, micaVersion: nil) == line)
    #expect(
      TranscriptStatus.startsWith(starts, asleep: false, provider: nil, micaVersion: nil) == line,
      "mid-start")
    #expect(
      TranscriptStatus.startsWith(starts, asleep: false, provider: nil, micaVersion: "1.200.0") == nil,
      "awake, no provider-changed")
    #expect(
      TranscriptStatus.startsWith(starts, asleep: false, provider: "anthropic", micaVersion: nil) == nil)
    #expect(
      TranscriptStatus.startsWith(starts, asleep: true, provider: "anthropic", micaVersion: "1.200.0")
        == line, "asleep again")
  }
}

/// Finding 102: the provider's display name; since 163713, MICA's own first, the table only
/// the fallback for an older MICA.
@Suite struct ProviderDisplayNameTests {
  @Test func micasDisplayNameComesFirst() {
    #expect(ProviderDisplayName.of("anthropic-opus", displayName: "Claude Code") == "Claude Code")
    #expect(ProviderDisplayName.of("z-ai", displayName: "Z.ai") == "Z.ai")
    #expect(ProviderDisplayName.of("anthropic-opus", displayName: "") == "Anthropic API", "empty: the table")
    #expect(ProviderDisplayName.of("anthropic-opus", displayName: nil) == "Anthropic API")
  }

  @Test func theTableMatchesTheSlashForm() {
    #expect(ProviderDisplayName.of("claude-code/opus") == "Claude Code")
    #expect(ProviderDisplayName.of("anthropic-opus/opus") == "Anthropic API")
    #expect(ProviderDisplayName.of("local-llm/qwen") == "local-llm/qwen", "unknown: the label as it is")
  }

  @Test func theKnownFamiliesReadAsTheirNames() {
    #expect(ProviderDisplayName.of("claude-code") == "Claude Code")
    #expect(ProviderDisplayName.of("claude-code-opus") == "Claude Code")
    #expect(ProviderDisplayName.of("anthropic") == "Anthropic API")
    #expect(ProviderDisplayName.of("anthropic-opus") == "Anthropic API")
    #expect(ProviderDisplayName.of("openai") == "OpenAI API")
    #expect(ProviderDisplayName.of("openai-gpt5") == "OpenAI API")
    #expect(ProviderDisplayName.of("openaicompat") == "OpenAI API", "openai* takes any suffix")
    #expect(ProviderDisplayName.of("Anthropic-Opus") == "Anthropic API", "in any case")
  }

  @Test func anyOtherLabelShowsAsItIs() {
    #expect(ProviderDisplayName.of("local-llm") == "local-llm")
    #expect(ProviderDisplayName.of("anthropicish") == "anthropicish", "only anthropic or anthropic-*")
    #expect(ProviderDisplayName.of("claude-codex") == "claude-codex")
    #expect(ProviderDisplayName.of("") == "")
  }

  @Test func aProviderRowIsTitledByItsNameThenTheConfiguredOne() {
    #expect(ProviderDisplayName.titled("anthropic") == "Anthropic API (anthropic)")
    #expect(ProviderDisplayName.titled("claude-code-sonnet") == "Claude Code (claude-code-sonnet)")
    #expect(ProviderDisplayName.titled("local-llm") == "local-llm", "the name alone when the two are the same")
  }
}
