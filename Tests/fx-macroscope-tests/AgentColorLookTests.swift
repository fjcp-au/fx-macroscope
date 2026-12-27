import AppKit
import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// An agent's own background colour (item 073538): which name an agent gets, and the tint
/// and swatch it is drawn with.
@MainActor
@Suite("Agent color look")
struct AgentColorLookTests {
  @Test func theSameStampGivesTheSameNameEveryTime() {
    let stamp = "2026-12-11-133719+0800"
    #expect(AgentColorLook.name(stamp: stamp, pins: [:]) == AgentColorLook.name(stamp: stamp, pins: [:]))
    #expect(AgentColorLook.name(stamp: stamp, pins: [:]) == AgentColor.name(forID: stamp))
  }

  @Test func aNameOfTheCoreSevenIsPicked() {
    for minute in 0..<60 {
      let stamp = "2026-12-11-13\(String(format: "%02d", minute))00+0800"
      let name = AgentColorLook.name(stamp: stamp, pins: [:])
      #expect(name.map { WindowColor.Name.core.contains($0) } == true)
    }
  }

  @Test func aPinWinsOverTheHash() {
    let stamp = "2026-12-11-133719+0800"
    #expect(AgentColorLook.name(stamp: stamp, pins: [stamp: .magenta]) == .magenta)
  }

  @Test func aNonePinGivesNoColor() {
    let stamp = "2026-12-11-133719+0800"
    let pins: [String: WindowColor.Name?] = [stamp: nil]
    #expect(AgentColorLook.name(stamp: stamp, pins: pins) == nil)
  }

  @Test func theNoneDefaultGivesNoColorToAnUnpinnedAgent() {
    let stamp = "2026-12-11-133719+0800"
    #expect(AgentColorLook.name(stamp: stamp, pins: [:], default: .none) == nil)
    #expect(AgentColorLook.name(stamp: stamp, pins: [:], default: .auto) == AgentColor.name(forID: stamp))
  }

  @Test func aPinBeatsTheNoneDefault() {
    let stamp = "2026-12-11-133719+0800"
    let pins: [String: WindowColor.Name?] = [stamp: .magenta]
    #expect(AgentColorLook.name(stamp: stamp, pins: pins, default: .none) == .magenta)
  }

  @Test func aRowWithNoStampHasNoColor() {
    #expect(AgentColorLook.name(stamp: nil, pins: [:]) == nil)
    #expect(AgentColorLook.name(stamp: "", pins: [:]) == nil)
  }

  @Test func theTintIsLightButNotThePlainBackground() {
    for name in WindowColor.Name.core {
      for dark in [false, true] {
        let plain = AgentColorLook.plain(dark: dark)
        let tint = AgentColorLook.tint(name, dark: dark)
        #expect(tint != plain, "\(name) \(dark ? "dark" : "light") differs from plain")
      }
    }
  }

  @Test func reducedTransparencyKeepsThePlainBackground() {
    #expect(AgentColorLook.tint(.vermilion, dark: false, reduced: true) == AgentColorLook.plain(dark: false))
  }

  /// The transcript's background as drawn for a pane whose agent has `name`.
  private func transcriptPixel(_ name: WindowColor.Name?) -> [Int] {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentColor = { name }
    let body = AgentPaneBodyView(pane: pane)
    let rep = ColumnsBackgroundTests.drawn(
      body, size: NSSize(width: 400, height: 400), in: .aqua)
    return ColumnsBackgroundTests.rgb(rep, x: rep.pixelsWide / 2, y: rep.pixelsHigh / 3)
  }

  /// 020349 (design row S1.3): the transcript is the mockup's flat `columnFill` whatever the
  /// agent's colour (the human, 2026-12-24, over 073538's tint there).
  @Test func theTranscriptsBackgroundIsTheSameForEveryAgent() {
    let plain = transcriptPixel(nil)
    #expect(transcriptPixel(.vermilion) == plain, "no tint for one agent")
    #expect(transcriptPixel(.navy) == plain, "nor for another")
  }

  /// An agent row's cell shows its colour bar; a row without a colour hides it, also when
  /// the cell is reused.
  @Test func theNameCellShowsTheColourBarAndHidesItWhenReused() {
    let cell = ListNameCell()
    var agent = ListRowLook(name: "a", symbol: "sparkles", help: "")
    agent.agentColor = .vermilion
    cell.show(agent, isFolder: false, row: "a")
    #expect(!cell.swatch.isHidden)
    #expect(cell.swatch.layer?.backgroundColor != nil)
    cell.show(ListRowLook(name: "notes.md", symbol: "doc", help: ""), isFolder: false, row: "f")
    #expect(cell.swatch.isHidden)
  }

  @Test func aRowLookCarriesItsColourAndANewOneNone() {
    #expect(ListRowLook(name: "f", symbol: "doc", help: "").agentColor == nil)
  }

  @Test func twoAgentsCanShowTwoTints() {
    let names = Set(
      (0..<30).compactMap { AgentColorLook.name(stamp: "2026-12-11-1\($0)3719+0800", pins: [:]) })
    #expect(names.count > 1)
  }
}
