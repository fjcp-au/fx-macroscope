import AppKit
import Foundation
import Observation
import MacroHarness
import MacsRemoteAPI
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// Sharing a window through its harness (step 8): `share` and `unshare` over a fake
/// connection, the port saved in `config.local.toml`, and the pairing link.
@MainActor
struct HarnessSharingTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-share-root")
  private let made = Made()
  final class Made {
    var value: [FakeConnection] = []
    /// How many shares `answerShare` has answered.
    var answered = 0
  }

  private func harness(_ root: URL? = nil) -> WindowHarness {
    let made = self.made
    return WindowHarness(root: root ?? self.root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
  }

  private func settle() async {
    await settleMainQueue()
  }

  /// Waits (up to two seconds) until the latest connection has written more than
  /// `seen` requests of `type`, and returns the last.
  private func request(_ type: String, seen: Int = 0) async throws -> [String: Any] {
    let deadline = Date.now.addingTimeInterval(2)
    while true {
      let found = made.value.last?.requests.filter { $0["type"] as? String == type } ?? []
      if found.count > seen, let last = found.last { return last }
      guard Date.now < deadline else { throw TimedOut(type: type) }
      await settle()
    }
  }

  struct TimedOut: Error { let type: String }

  // MARK: The harness

  @Test func shareSendsThePortAndTokenAndGetsThePortBound() async throws {
    let h = harness()
    async let port = h.share(port: 8123, token: "tok")
    let share = try await request("share")
    #expect(share["port"] as? Int == 8123)
    #expect(share["token"] as? String == "tok")
    let c = try #require(made.value.last)
    c.feed(#"{"type":"shared","req":"\#(share["req"] as! String)","port":8123}"#)
    #expect(try await port == 8123)
    #expect(h.sharedPort == 8123)

    h.unshare()
    await settle()
    #expect(c.requests.last?["type"] as? String == "unshare")
    #expect(h.sharedPort == nil)
  }

  @Test func aRefusedShareSaysWhy() async throws {
    let h = harness()
    async let port = h.share(port: nil, token: "tok")
    let share = try await request("share")
    #expect(share["port"] == nil, "no port: the system picks")
    made.value.last?.feed(#"{"type":"error","req":"\#(share["req"] as! String)","message":"port 8123 is in use"}"#)
    do {
      _ = try await port
      Issue.record("shared anyway")
    } catch {
      #expect(error.localizedDescription == "fx-macroharness: port 8123 is in use")
    }
    #expect(h.sharedPort == nil)
  }

  @Test func whenTheHarnessDiesSharingEndsAndSaysWhy() async throws {
    let h = harness()
    var why: [String] = []
    h.onSharingEnded = { why.append($0) }
    async let port = h.share(port: 8123, token: "tok")
    let share = try await request("share")
    let c = try #require(made.value.last)
    c.feed(#"{"type":"shared","req":"\#(share["req"] as! String)","port":8123}"#)
    _ = try await port
    c.client.transportClosed()
    c.deliver(.exited(1))
    await settle()
    #expect(h.sharedPort == nil)
    #expect(why.count == 1)
    #expect(why.first?.contains("fx-macroharness ended") == true)
  }

  // MARK: The place source (scki 7.14.0)

  private static func hello(features: [String]) -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-share-root","client":1,"features":[\#(list)]}"#
  }

  /// A started harness whose hello offers `features`.
  private func started(features: [String]) async throws -> (WindowHarness, FakeConnection) {
    let h = harness()
    try h.start()
    let c = try #require(made.value.last)
    c.feed(Self.hello(features: features))
    await settle()
    return (h, c)
  }

  @Test func shareNamesThePlaceSourceOnlyWhenTheHubTakesAPlace() async throws {
    let (h, c) = try await started(features: ["place"])
    async let port = h.share(port: 8123, token: "tok", placeSource: "phone-1")
    let share = try await request("share")
    #expect(share["place_source"] as? String == "phone-1")
    c.feed(#"{"type":"shared","req":"\#(share["req"] as! String)","port":8123}"#)
    _ = try await port

    let (old, oc) = try await started(features: [])
    async let oldPort = old.share(port: 8124, token: "tok", placeSource: "phone-1")
    let oldShare = try await request("share")
    #expect(oldShare["place_source"] == nil, "a hub without place is never told")
    oc.feed(#"{"type":"shared","req":"\#(oldShare["req"] as! String)","port":8124}"#)
    _ = try await oldPort
  }

  @Test func setPlaceSourceTellsAHubThatTakesAPlaceAndNoOther() async throws {
    let (h, c) = try await started(features: ["place"])
    h.setPlaceSource("phone-1")
    let told = try await request("place-source")
    #expect(told["device"] as? String == "phone-1")
    c.feed(#"{"type":"place-source","req":"\#(told["req"] as! String)","device":"phone-1"}"#)
    h.setPlaceSource(nil)
    let withdrawn = try await request("place-source", seen: 1)
    #expect(withdrawn["device"] is NSNull, "nil withdraws the source")

    let (old, oc) = try await started(features: [])
    old.setPlaceSource("phone-1")
    await settle()
    #expect(!oc.requests.contains { $0["type"] as? String == "place-source" })
  }

  @Test func aLocalHarnessPassesOnOffersAndChanges() async throws {
    let (h, c) = try await started(features: ["place"])
    var offered: [PlaceDevice] = []
    var gone: [PlaceGone?] = []
    h.onPlaceOffered = { offered.append($0) }
    h.onPlaceChanged = { _, why in gone.append(why) }
    c.feed(#"{"type":"place-offered","device":"phone-1","device_name":"iPhone 17 Pro"}"#)
    c.feed(#"{"type":"place-changed","place":null,"why":"off"}"#)
    await settle()
    #expect(offered == [PlaceDevice(id: "phone-1", name: "iPhone 17 Pro")])
    #expect(gone == [.off])
  }

  // MARK: The window

  private func model(
    sharePort: Int? = nil, saved: SavedPorts = SavedPorts(), shared: SavedShared = SavedShared()
  ) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.readSharePort = { _ in saved.ports.last ?? sharePort }
    model.writeSharePort = { _, port in saved.ports.append(port) }
    model.readShared = { _ in shared.value }
    model.writeShared = { _, value in
      shared.value = value
      shared.writes += 1
    }
    model.sharingToken = { "mac-token" }
    model.openTestMacrospace(root.path, microspaces: [])
    return model
  }

  final class SavedPorts { var ports: [Int] = [] }
  final class SavedShared {
    var value = false
    var writes = 0
    init(_ value: Bool = false) { self.value = value }
  }

  private func shares() -> Int {
    made.value.last?.requests.filter { $0["type"] as? String == "share" }.count ?? 0
  }

  // MARK: Sharing survives restarts (fx-agents-arch backlog 20261108062739-nanovisor)

  @Test func aShareIsRememberedAndStopSharingForgetsIt() async throws {
    let shared = SavedShared()
    let model = model(shared: shared)
    model.shareThroughHarness(token: "tok")
    await settle()
    #expect(!shared.value, "not until the harness has shared")
    try await answerShare(port: 50123)
    #expect(shared.value)
    model.unshareThroughHarness()
    await settle()
    #expect(!shared.value)
  }

  @Test func closingTheWindowKeepsItRemembered() async throws {
    let shared = SavedShared()
    let model = model(shared: shared)
    model.shareThroughHarness(token: "tok")
    await settle()
    try await answerShare(port: 50123)
    model.shutDown(.windowClose)
    #expect(shared.value, "closing or quitting isn't Stop Sharing")
  }

  @Test func aRememberedWindowSharesAgainWhenItsHarnessStarts() async throws {
    let model = model(saved: SavedPorts(), shared: SavedShared(true))
    model.writeSharePort?(try #require(model.macrospace), 50123)
    #expect(model.harnessSharing == .off)
    try model.windowHarness?.start()
    let share = try await request("share")
    #expect(share["port"] as? Int == 50123, "the saved port")
    #expect(share["token"] as? String == "mac-token", "the Mac's token")
    try await answerShare(port: 50123)
    #expect(model.harnessSharing == .on(port: 50123, token: "mac-token"))
  }

  @Test func aWindowNotRememberedStaysUnshared() async throws {
    let model = model()
    try model.windowHarness?.start()
    await settle()
    #expect(model.harnessSharing == .off)
    #expect(shares() == 0)
  }

  @Test func aRestartedHarnessSharesAgain() async throws {
    let shared = SavedShared()
    let model = model(shared: shared)
    model.shareThroughHarness(token: "mac-token")
    await settle()
    try await answerShare(port: 50123)
    let first = try #require(made.value.last)
    first.client.transportClosed()
    first.deliver(.exited(1))
    await settle()
    guard case .failed = model.harnessSharing else {
      Issue.record("not failed: \(model.harnessSharing)")
      return
    }
    #expect(shared.value, "the harness dying isn't Stop Sharing")

    try model.windowHarness?.start()
    #expect(made.value.count == 2)
    made.answered = 0
    try await answerShare(port: 50123)
    #expect(model.harnessSharing == .on(port: 50123, token: "mac-token"))
  }

  @Test func aFailedShareAgainKeepsTheSettingAndStopSharingClearsIt() async throws {
    let shared = SavedShared(true)
    let model = model(sharePort: 8123, shared: shared)
    try model.windowHarness?.start()
    let share = try await request("share")
    made.value.last?.feed(#"{"type":"error","req":"\#(share["req"] as! String)","message":"port 8123 is in use"}"#)
    await settle()
    #expect(model.harnessSharing == .failed("fx-macroharness: port 8123 is in use"))
    #expect(shared.value)
    #expect(shared.writes == 0)
    model.unshareThroughHarness()
    await settle()
    #expect(model.harnessSharing == .off)
    #expect(!shared.value)
  }

  @Test func aSecondStartWhileSharingDoesntShareTwice() async throws {
    let model = model(shared: SavedShared(true))
    model.resumeSharingIfRemembered()
    #expect(model.harnessSharing == .starting)
    _ = try await request("share")
    await settle()
    model.resumeSharingIfRemembered()
    #expect(shares() == 1)
  }

  @Test func theManagerResumesARememberedMacrospaceAsItOpens() async throws {
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try Data(MacroSpaceFolder.defaultConfigText.utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL.resolvingSymlinksInPath()
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "share-tests-\(UUID())")!)
    manager.settings.setSharePort(50123, for: MacroSpaceFolder.settingsKey(for: root))
    manager.settings.setShared(true, for: MacroSpaceFolder.settingsKey(for: root))
    let tokens = MemoryTokens()
    tokens.saved[WindowManager.macTokenAccount] = SharingToken(existing: "kept-token")
    manager.tokenStore = tokens
    let made = self.made
    let model = manager.makeModel(factory: FakeSessionPaneFactory())
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    manager.register(model: model, window: nil)
    manager.openMacroSpace(at: root)
    let share = try await request("share")
    #expect(share["port"] as? Int == 50123)
    #expect(share["token"] as? String == "kept-token")
  }

  /// Answers the next share not yet answered with `shared` at `port`.
  private func answerShare(port: Int) async throws {
    let share = try await request("share", seen: made.answered)
    made.answered += 1
    made.value.last?.feed(#"{"type":"shared","req":"\#(share["req"] as! String)","port":\#(port)}"#)
    await settle()
  }

  @Test func aFirstShareSavesThePortTheHarnessPicked() async throws {
    let saved = SavedPorts()
    let model = model(saved: saved)
    #expect(model.sharesThroughHarness)
    model.shareThroughHarness(token: "tok")
    await settle()
    #expect(model.harnessSharing == .starting)
    let share = try await request("share")
    #expect(share["port"] == nil)
    try await answerShare(port: 50123)
    #expect(model.harnessSharing == .on(port: 50123, token: "tok"))
    #expect(saved.ports == [50123], "saved, so the pairing outlasts this share")

    model.unshareThroughHarness()
    await settle()
    #expect(model.harnessSharing == .off)
    #expect(made.value.last?.requests.last?["type"] as? String == "unshare")

    // The next share asks for the saved port, and saves nothing new.
    model.shareThroughHarness(token: "tok")
    await settle()
    let again = try await request("share", seen: 1)
    #expect(again["port"] as? Int == 50123)
    try await answerShare(port: 50123)
    #expect(saved.ports == [50123])
  }

  @Test func aRefusedShareShowsTheHarnessesMessage() async throws {
    let model = model(sharePort: 8123)
    model.shareThroughHarness(token: "tok")
    await settle()
    let share = try await request("share")
    made.value.last?.feed(#"{"type":"error","req":"\#(share["req"] as! String)","message":"port 8123 is in use"}"#)
    await settle()
    #expect(model.harnessSharing == .failed("fx-macroharness: port 8123 is in use"))
  }

  @Test func anotherMacrospaceEndsTheShare() async throws {
    let model = model()
    model.shareThroughHarness(token: "tok")
    await settle()
    try await answerShare(port: 50123)
    model.isSharePopoverShown = true
    model.openTestMacrospace("/tmp/macs-share-other", microspaces: [])
    #expect(model.harnessSharing == .off)
    #expect(!model.isSharePopoverShown)
  }

  @Test func theFooterRedrawsWithTheShareButtonOnceTheHarnessIsMade() {
    // The window draws before its macrospace's harness exists: the footer reads
    // `sharesThroughHarness`, and must hear when it turns true, or it draws no Share
    // button and the share popover (anchored to it) never shows.
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    final class Fired: @unchecked Sendable { var value = false }
    let fired = Fired()
    let before = withObservationTracking {
      model.sharesThroughHarness
    } onChange: {
      fired.value = true
    }
    #expect(!before)
    model.openTestMacrospace(root.path, microspaces: [])
    #expect(model.sharesThroughHarness)
    #expect(fired.value, "the footer is told")
  }

  @Test func aWindowWithNoHarnessDoesntShare() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.makeHarness = { _ in nil }
    model.openTestMacrospace(root.path, microspaces: [])
    #expect(!model.sharesThroughHarness)
  }

  // MARK: The manager

  @Test func theManagerSharesWithTheMacsTokenAndLinksInThePairingFormat() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let store = MemoryTokens()
    store.saved[WindowManager.macTokenAccount] = SharingToken(existing: "kept-token")
    manager.tokenStore = store
    let model = model()
    manager.shareThroughHarness(model)
    #expect(model.isSharePopoverShown)
    let share = try await request("share")
    #expect(share["token"] as? String == "kept-token", "the Keychain's token")
    try await answerShare(port: 50123)
    let url = try #require(manager.harnessPairingURL(model))
    let link = try #require(PairingLink(string: url.absoluteString))
    #expect(link.token == "kept-token")
    #expect(link.baseURL.port == 50123)

    // Asked again while shared: the popover again, no second share.
    let shares = made.value.last?.requests.filter { $0["type"] as? String == "share" }.count
    manager.shareThroughHarness(model)
    #expect(made.value.last?.requests.filter { $0["type"] as? String == "share" }.count == shares)
  }

  @Test func thePopoverIsTheSharedSizeFromItsFirstShowing() async throws {
    // AppKit places the popover for its size when it opens, which is while sharing is
    // still starting: grown later, the QR code ran off a button low on the screen.
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.tokenStore = MemoryTokens()
    let model = model()
    let popover = HarnessSharePopover(model: model, manager: manager)
    let off = popover.view.fittingSize
    manager.shareThroughHarness(model)
    #expect(model.harnessSharing == .starting)
    popover.refresh()
    let starting = popover.view.fittingSize
    try await answerShare(port: 50123)
    #expect(model.harnessSharing.isOn)
    popover.refresh()
    let shared = popover.view.fittingSize
    #expect(popover.pairing.alphaValue == 1, "the pairing layout shows once shared")
    #expect(shared.height > 300, "the QR code is in it")
    #expect(starting == shared)
    #expect(off == shared)
  }

  @Test func withNoTokenKeptANewOneIsMadeAndKept() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let store = MemoryTokens()
    manager.tokenStore = store
    let token = manager.sharingToken()
    #expect(store.saved[WindowManager.macTokenAccount] == token)
    #expect(manager.sharingToken() == token)
  }

  private final class MemoryTokens: SharingTokenKeeping {
    var saved: [String: SharingToken] = [:]
    func save(_ token: SharingToken, for account: String) throws { saved[account] = token }
    func load(for account: String) -> SharingToken? { saved[account] }
  }

  // MARK: Where they're kept (config v2)

  @Test func theSharePortAndTheFlagAreThisMacsSettingsPerMacrospace() throws {
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "share-keys-\(UUID())")!)
    #expect(settings.sharePort(for: "local:/a") == nil)
    #expect(!settings.shared(for: "local:/a"))
    settings.setSharePort(50123, for: "local:/a")
    settings.setShared(true, for: "local:/a")
    #expect(settings.sharePort(for: "local:/a") == 50123)
    #expect(settings.shared(for: "local:/a"))
    #expect(settings.sharePort(for: "local:/b") == nil, "each macrospace its own")
    #expect(!settings.shared(for: "local:/b"))
    settings.setShared(false, for: "local:/a")
    #expect(!settings.shared(for: "local:/a"))
    #expect(settings.sharePort(for: "local:/a") == 50123, "Stop Sharing keeps the port")
  }

  @Test func theConfigsSharePortWinsOverTheSavedOne() throws {
    let model = model()
    model.readSharePort = nil
    model.writeSharePort = nil
    model.readShared = nil
    model.writeShared = nil
    model.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "share-config-\(UUID())")!)
    let key = try #require(model.macrospace).settingsKey
    #expect(model.savedSharePort == nil)
    model.saveSharePort(50123)
    model.rememberShared(true)
    #expect(model.savedSharePort == 50123, "saved in this Mac's settings")
    #expect(model.settings.sharePort(for: key) == 50123)
    #expect(model.isRememberedShared)
    var config = MacroSpaceConfig()
    config.sharePort = 9001
    model.open(macrospace: MacroSpaceFolder(root: root, config: config))
    #expect(model.savedSharePort == 9001, "the config's [macroscope] share-port wins")
  }
}
