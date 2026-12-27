import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

struct InstallFolderTests {
  let home = URL(fileURLWithPath: "/Users/nobody-test", isDirectory: true)
  let root = "/Users/nobody-test/.local/share/fx-agents/last-known-good"

  func bin(_ bundle: String) -> String? {
    InstallFolder.binDirectory(forBundle: URL(fileURLWithPath: bundle), home: home)?.path
  }

  @Test func aBundleInLastKnownGoodFindsItsBin() {
    #expect(bin("\(root)/Applications/FXMacroscope.app") == "\(root)/bin")
  }

  @Test func productionAndEveryOtherPlaceKeepToday() {
    #expect(bin("/Users/nobody-test/Applications/FXMacroscope.app") == nil)
    #expect(bin("/Users/nobody-test/Development/fx-macroscope/tmp/DerivedData/FXMacroscope.app") == nil)
    // a candidate in scratch space, and a test home with its own look-alike folder
    #expect(bin("/var/scratch/last-known-good/Applications/FXMacroscope.app") == nil)
    #expect(
      bin("/tmp/home/.local/share/fx-agents/last-known-good/Applications/FXMacroscope.app") == nil)
    // not directly inside Applications
    #expect(bin("\(root)/Applications/sub/FXMacroscope.app") == nil)
    #expect(bin("\(root)/FXMacroscope.app") == nil)
  }

  @Test func theWordIsBareInProductionAndAnAbsoluteQuotedPathInLastKnownGood() {
    #expect(InstallFolder.shellWord("fx-macromail", bin: nil) == "fx-macromail")
    let lkg = URL(fileURLWithPath: "\(root)/bin")
    #expect(InstallFolder.shellWord("fx-macromail", bin: lkg) == "'\(root)/bin/fx-macromail'")
  }

  let lkgBin = URL(fileURLWithPath: "/Users/nobody-test/.local/share/fx-agents/last-known-good/bin")

  func quoted(_ name: String) -> String { "'\(lkgBin.path)/\(name)'" }

  @Test func aRemoteStartUsesTheBareNameNeverThisMacsPath() {
    let host = SSHHost(name: "laptop", destination: "user@laptop.local")
    let script = InstallFolder.$override.withValue(InstallFolder.Override(bin: lkgBin)) {
      LaunchCommand.remote(.microAgent, on: host, in: "/srv/x", inheriting: [:]).arguments.last ?? ""
    }
    #expect(LaunchCommand.bareMicroAgentCommand == "fx-microharness")
    #expect(script.contains(#"exec fx-microharness "$1""#))
    #expect(!script.contains("last-known-good"))
  }

  @Test func theLocalCommandsCarryTheQuotedAbsolutePathFromTheBinInForce() {
    let dir = URL(fileURLWithPath: "/Users/nobody-test/ws")
    InstallFolder.$override.withValue(InstallFolder.Override(bin: lkgBin)) {
      let agent = LaunchCommand.microAgent(in: dir, inheriting: [:])
      #expect(agent.arguments[3] == #"exec \#(quoted("fx-microharness")) "$1""#)
      let anonymous = agent.anonymous()
      #expect(
        anonymous.arguments[3].hasPrefix(
          "exec \(quoted("fx-microharness")) \(LaunchCommand.anonymousFlag)"))
      let mover = LaunchCommand.macromail(root: dir, inheriting: [:])
      #expect(mover.arguments[3] == #"exec \#(quoted("fx-macromail")) run -r "$1""#)
      let harness = LaunchCommand.macroHarness(root: dir, inheriting: [:])
      #expect(harness.arguments[3] == #"exec \#(quoted("fx-macroharness")) --root "$1""#)
      let noMacrospace = LaunchCommand.anonymousMacroHarness(folders: [], inheriting: [:])
      #expect(
        noMacrospace.arguments[3] == #"exec \#(quoted("fx-macroharness")) --anonymous "$@""#)
    }
  }

  @Test func linksAreResolvedBeforeTheFolderIsChecked() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let fm = FileManager.default
    let realRoot = try scratch.dir("elsewhere/lkg")
    let lkg = home.appendingPathComponent(".local/share/fx-agents/last-known-good")
    try fm.createDirectory(at: lkg.deletingLastPathComponent(), withIntermediateDirectories: true)
    func found(_ bundle: URL) -> String? {
      InstallFolder.binDirectory(forBundle: bundle, home: home)?.resolvingSymlinksInPath().path
    }

    // last-known-good itself a link to a real folder
    try fm.createSymbolicLink(at: lkg, withDestinationURL: realRoot)
    try fm.createDirectory(
      at: realRoot.appendingPathComponent("Applications/FXMacroscope.app"),
      withIntermediateDirectories: true)
    let expected = realRoot.appendingPathComponent("bin").resolvingSymlinksInPath().path
    #expect(found(lkg.appendingPathComponent("Applications/FXMacroscope.app")) == expected)

    // a link elsewhere to a bundle inside it
    let outside = try scratch.dir("links")
    let link = outside.appendingPathComponent("FXMacroscope.app")
    try fm.createSymbolicLink(
      at: link, withDestinationURL: lkg.appendingPathComponent("Applications/FXMacroscope.app"))
    #expect(found(link) == expected)

    // a link inside Applications to a bundle elsewhere
    let stray = try scratch.dir("stray/Other.app")
    let inside = realRoot.appendingPathComponent("Applications/Other.app")
    try fm.createSymbolicLink(at: inside, withDestinationURL: stray)
    #expect(found(lkg.appendingPathComponent("Applications/Other.app")) == nil)
  }

  @Test func thisTestBuildIsNotLastKnownGood() {
    #expect(InstallFolder.bin == nil)
    #expect(LaunchCommand.microAgentCommand == "fx-microharness")
    #expect(LaunchCommand.macromailCommand == "fx-macromail")
    #expect(LaunchCommand.macroHarnessCommand == "fx-macroharness")
  }
}
