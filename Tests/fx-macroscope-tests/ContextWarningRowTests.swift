import AppKit
import Foundation
import MacsModel
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The row's context warning (004435, macs's part): from the wire to the State cell.
@MainActor
struct ContextWarningRowTests {
  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/context-warning-\(UUID())"))
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "list-\(UUID())")!)
    return model
  }

  private func agent(in model: AppModel) throws -> Session.ID {
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.newSession(in: microspace.id))
    model.store.markStarting(id)
    return id
  }

  private let warned = ListRowState(
    level3: .agent(.idle), kick: nil, warning: ContextWarning(tokens: 134_000, maxTokens: 100_000))

  // MARK: The wire to the event

  @Test func aPromptAndAContextStatusHandTheFiguresOn() {
    let pane = ProtocolPane(activityInterval: 3600)
    var figures: [[Int?]] = []
    pane.onEvent = {
      if case .contextChanged(let tokens, let maxTokens, _) = $0 {
        figures.append([tokens, maxTokens])
      }
    }
    pane.transcript.started()
    pane.receive(
      .message(
        .prompt(percent: 40, provider: "p", conversation: "c", tokens: 134_000, maxTokens: 100_000)))
    pane.receive(
      .message(.contextStatus(percent: 41, cacheExpiresAt: nil, tokens: 90_000, maxTokens: 100_000)))
    #expect(figures == [[134_000, 100_000], [90_000, 100_000]])
  }

  // MARK: The event to the row's state

  @Test func theEventReachesTheRowsStateAndItLiftsWhenTheCallIsUnder() throws {
    let model = model()
    let id = try agent(in: model)
    #expect(model.listState(of: .session(id))?.warning == nil)
    model.handle(.contextChanged(tokens: 134_000, maxTokens: 100_000), from: id)
    #expect(model.listState(of: .session(id))?.warning?.detail == "Context 134k (max 100k)")
    model.handle(.contextChanged(tokens: 0, maxTokens: 100_000), from: id)
    #expect(model.listState(of: .session(id))?.warning == nil, "a compaction sends 0")
  }

  /// 175632: an estimate over the maximum (a resumed agent's `cache.json` figure) shows no
  /// warning; the first real figure brings it.
  @Test func anEstimateOverTheMaximumShowsNoWarningUntilARealFigure() throws {
    let model = model()
    let id = try agent(in: model)
    model.handle(.contextChanged(tokens: 134_000, maxTokens: 100_000, estimate: true), from: id)
    #expect(model.listState(of: .session(id))?.warning == nil)
    model.handle(.contextChanged(tokens: 134_000, maxTokens: 100_000, estimate: false), from: id)
    #expect(model.listState(of: .session(id))?.warning?.detail == "Context 134k (max 100k)")
  }

  @Test func theEstimateFlagTravelsFromThePrompt() {
    let pane = ProtocolPane(activityInterval: 3600)
    var flags: [Bool] = []
    pane.onEvent = { if case .contextChanged(_, _, let estimate) = $0 { flags.append(estimate) } }
    pane.transcript.started()
    pane.receive(
      .message(
        .prompt(
          percent: 40, provider: "p", conversation: "c", tokens: 134_000, maxTokens: 100_000,
          estimate: true)))
    pane.receive(
      .message(
        .contextStatus(
          percent: 41, cacheExpiresAt: nil, tokens: 90_000, maxTokens: 100_000, estimate: false)))
    #expect(flags == [true, false])
  }

  @Test func theFiguresClearWithTheRuntimeSignals() throws {
    let model = model()
    let id = try agent(in: model)
    model.store.recordContext(id, tokens: 134_000, maxTokens: 100_000)
    #expect(model.store.session(id)?.contextTokens == 134_000)
    model.store.markExited(id, code: 0)
    #expect(model.store.session(id)?.contextTokens == nil)
    #expect(model.store.session(id)?.contextMaxTokens == nil)
  }

  // MARK: The cell and the column

  @Test func theCellShowsTheWarningAndTheTooltipAndDropsThemTogether() {
    let cell = ListStateCell()
    cell.show(warned)
    let text = cell.textField?.stringValue ?? ""
    #expect(text.hasSuffix("\u{26A0} Context 134k (max 100k)"))
    #expect(text.hasPrefix(warned.words()))
    #expect(cell.toolTip?.contains("Context 134k (max 100k)") == true)
    cell.show(ListRowState(level3: .agent(.idle), kick: nil))
    #expect(cell.textField?.stringValue == ListRowState(level3: .agent(.idle), kick: nil).words())
    #expect(cell.toolTip == nil)
  }

  @Test func theWarningIsNotTheOrangeOfNeedsYou() {
    for name in [NSAppearance.Name.aqua, .darkAqua] {
      let appearance = NSAppearance(named: name)!
      var warning: [CGFloat] = [0, 0, 0]
      var orange: [CGFloat] = [0, 0, 0]
      appearance.performAsCurrentDrawingAppearance {
        let a = ContextWarning.color.usingColorSpace(.sRGB)!
        let b = NSColor.systemOrange.usingColorSpace(.sRGB)!
        warning = [a.redComponent, a.greenComponent, a.blueComponent]
        orange = [b.redComponent, b.greenComponent, b.blueComponent]
      }
      #expect(warning != orange, "\(name.rawValue)")
    }
  }
}
