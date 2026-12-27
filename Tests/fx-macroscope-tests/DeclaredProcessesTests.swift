import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The declared processes (item 074504, `AppModel+DeclaredProcesses.swift`): the harness's
/// `processes` list makes a row per process in the macrospace's Services group, its
/// icon in its state's colour; a click opens its log.
@MainActor
struct DeclaredProcessesTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// maha's example line, as its `docs/protocol.md` has it ("Declared processes").
  private static let mahasExample =
    #"{"type":"processes","items":[{"name":"install-page","microspace":"apps/isos","state":"running","pid":4711,"log":"/Users/me/.local/state/fx-agents/macroharness/processes/fx-agents-0123456789abcdef/apps-isos-install-page.log"},{"name":"tunnel","microspace":"notes","state":"elsewhere","log":"/Users/me/.local/state/fx-agents/macroharness/processes/fx-agents-0123456789abcdef/notes-tunnel.log"}]}"#

  /// A window whose harness has said hello, offering `processes`; its macrospace `ms` holds
  /// the microspace `ms/a`.
  private func rig(features: String = #""processes""#) async throws -> (AppModel, FakeConnection, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [root.appendingPathComponent("a").path], collapsed: [],
      collapsedWrites: CollapsedWrites())
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":[\#(features)]}"#
    )
    await settle()
    return (model, connection, scratch)
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// One process of microspace `a`, its log at `log`.
  private func line(state: String, log: String, pid: Int? = nil) -> String {
    let pidField = pid.map { #""pid":\#($0),"# } ?? ""
    return #"{"type":"processes","items":[{"name":"serve","microspace":"a","state":"\#(state)",\#(pidField)"log":"\#(log)"}]}"#
  }

  /// The processes sort in by name with the group's other services (item 131403).
  @Test func mahasExampleSortsInToTheMacrospacesServicesGroup() async throws {
    let (model, connection, scratch) = try await rig()
    _ = scratch
    connection.feed(Self.mahasExample)
    await settle()
    let rows = model.serviceItems(.macrospace, depth: 1)
    let isos = AppModel.ProcessPlace(microspace: "apps/isos", name: "install-page")
    let tunnel = AppModel.ProcessPlace(microspace: "notes", name: "tunnel")
    #expect(
      rows.map { model.listRowLook(of: $0).name }
        == ["Default Provider", "isos install-page", "Mailer", "notes tunnel", "Resumer"])
    #expect(rows[1].id == AnyHashable(isos) && rows[3].id == AnyHashable(tunnel))
    #expect(model.listKind(of: .process(isos), fileKinds: FileKinds()) == "Service")
    let look = model.listRowLook(of: try #require(rows.first { $0.id == AnyHashable(isos) }))
    #expect(look.help.hasSuffix("apps-isos-install-page.log\npid 4711"), "the log's path, then the pid")
    #expect(look.state?.words == "Running")
  }

  /// A declaration's `title` labels its row (item 231716); a blank one, or none, leaves
  /// `<microspace> <name>`.
  @Test func aTitleLabelsTheRow() async throws {
    let (model, connection, scratch) = try await rig()
    _ = scratch
    connection.feed(
      #"{"type":"processes","items":[{"name":"install-page","title":"FXIsoscope install page","microspace":"apps/isos","state":"running","log":"/x/a.log"},{"name":"tunnel","title":"  ","microspace":"notes","state":"running","log":"/x/b.log"},{"name":"serve","microspace":"a","state":"running","log":"/x/c.log"}]}"#
    )
    await settle()
    let names = model.serviceItems(.macrospace, depth: 1).map { model.listRowLook(of: $0).name }
    #expect(names == ["a serve", "Default Provider", "FXIsoscope install page", "Mailer", "notes tunnel", "Resumer"])
    #expect(AppModel.processTitle(.init(microspace: "a", name: "serve"), title: "Web") == "Web")
    #expect(AppModel.processTitle(.init(microspace: "a", name: "serve"), title: "") == "a serve")
    #expect(AppModel.processTitle(.init(microspace: ".", name: "serve")) == "serve")
  }

  @Test func eachStateHasItsColour() {
    let cases: [(HarnessProcessState, String, StateLevel2, StatusTone, Bool)] = [
      (.running, "Running", .working, .working, true),
      (.restarting, "Restarting", .waking, .idle, true),
      (.failed, "Failed", .waitingOnYou, .needsYou, true),
      (.elsewhere, "Elsewhere", .off, .ended, false),
      (.stopped, "Stopped", .off, .ended, false),
      (.unknown("paused"), "paused", .unknown, .needsYou, false),
    ]
    for (state, words, level2, tone, filled) in cases {
      let nav = AppModel.processNavState(state)
      #expect(nav.words == words)
      #expect(nav.level2 == level2, "\(words)")
      #expect(nav.look.tone == tone, "\(words)")
      #expect(nav.look.filled == filled, "\(words)")
    }
    #expect(AppModel.processNavState(.restarting).look.pulses, "restarting pulses")
  }

  @Test func eachStatesRowWearsItsLook() async throws {
    let (model, connection, scratch) = try await rig()
    _ = scratch
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    for (state, filled) in [("running", true), ("restarting", true), ("failed", true), ("elsewhere", false)] {
      connection.feed(line(state: state, log: "/var/log/x.log"))
      await settle()
      let row = try #require(model.serviceItems(.macrospace, depth: 1).first { $0.id == AnyHashable(place) })
      let look = model.listRowLook(of: row)
      let nav = try #require(look.state, "\(state)")
      #expect(nav == model.navState(of: row.kind))
      #expect(
        look.icon == .symbol(filled ? SidebarSymbols.processFill : SidebarSymbols.process), "\(state)")
      #expect(look.tint == .tone(nav.look.tone), "\(state)")
      #expect(!look.isQuiet, "\(state)")
    }
  }

  /// The menu's titles for a process row's plan.
  private func titles(_ model: AppModel, _ place: AppModel.ProcessPlace) throws -> [String] {
    let row = try #require(model.serviceItems(.macrospace, depth: 1).first { $0.id == AnyHashable(place) })
    return model.rowMenuPlan(for: [model.target(of: row)], row: row, canRename: false).flatMap { $0 }.map(\.title)
  }

  @Test func aRowShowsStopOrStartByItsStateWhenTheHarnessOffersControl() async throws {
    let (model, connection, scratch) = try await rig(features: #""processes","process-control""#)
    _ = scratch
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    for (state, expected) in [
      ("running", ["Stop"]), ("restarting", ["Stop"]), ("failed", ["Stop"]), ("stopped", ["Start"]),
      ("elsewhere", []), ("paused", []),
    ] {
      connection.feed(line(state: state, log: "/x/a.log"))
      await settle()
      #expect(try titles(model, place) == expected, "\(state)")
    }
  }

  @Test func aRowShowsNeitherWithoutProcessControl() async throws {
    let (model, connection, scratch) = try await rig()
    _ = scratch
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    for state in ["running", "stopped"] {
      connection.feed(line(state: state, log: "/x/a.log"))
      await settle()
      #expect(try titles(model, place).isEmpty, "\(state)")
    }
  }

  @Test func chooseStopOrStartSendsTheRequestWithTheRowsKeys() async throws {
    let (model, connection, scratch) = try await rig(features: #""processes","process-control""#)
    _ = scratch
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    connection.feed(line(state: "running", log: "/x/a.log"))
    await settle()
    let stop = try #require(model.processControlEntries(place).first)
    model.perform(stop)
    connection.feed(line(state: "stopped", log: "/x/a.log"))
    await settle()
    let start = try #require(model.processControlEntries(place).first)
    model.perform(start)
    let sent = connection.requests.compactMap { $0["type"] as? String }.filter { $0.hasPrefix("process-") }
    #expect(sent == ["process-stop", "process-start"])
    let last = try #require(connection.requests.last)
    #expect(last["microspace"] as? String == "a")
    #expect(last["name"] as? String == "serve")
  }

  @Test func aClickOpensALogOutsideTheMicrospacesInTheMacsApp() async throws {
    let (model, connection, scratch) = try await rig()
    try scratch.dir("state")
    let log = try scratch.file("state/a-serve.log")
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    connection.feed(line(state: "running", log: log.path, pid: 12))
    await settle()
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    model.setSidebarSelection([AnyHashable(place)])
    #expect(opened.isEmpty, "the keys open nothing outside the app")
    model.selectByClick { model.selectSidebarRow(AnyHashable(place)) }
    #expect(opened.map(\.path) == [log.path])
    let row = try #require(model.serviceItems(.macrospace, depth: 1).first { $0.id == AnyHashable(place) })
    #expect(model.canOpenListRow(row))
    #expect(model.openListRow(row), "a double-click opens it too")
    #expect(opened.count == 2)
  }

  @Test func aGoneLogOrAGoneProcessOpensNothing() async throws {
    let (model, connection, scratch) = try await rig()
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    connection.feed(line(state: "failed", log: scratch.url.appendingPathComponent("none.log").path))
    await settle()
    let place = AppModel.ProcessPlace(microspace: "a", name: "serve")
    #expect(!model.openProcessLog(place, byClick: true), "no log yet")
    #expect(!model.openProcessLog(AppModel.ProcessPlace(microspace: "a", name: "gone"), byClick: true))
    connection.feed(line(state: "running", log: ""))
    await settle()
    let row = try #require(model.serviceItems(.macrospace, depth: 1).first { $0.id == AnyHashable(place) })
    #expect(!model.canOpenListRow(row), "a double-click opens nothing with no log")
    #expect(!model.openProcessLog(place, byClick: true), "an empty log opens nothing")
    #expect(opened.isEmpty)
  }
}
