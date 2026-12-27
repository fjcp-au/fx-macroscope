import AppKit
import MacsSharedSwiftUI
import SwiftTerm
import SwiftUI
import Testing

@testable import fx_macroscope

/// Blue means "active": the terminal cursor and the sharing chip's icon (the human, 15 Nov).
@MainActor
struct HumanInputBlueTests {
  private func rgb(_ color: NSColor, _ name: NSAppearance.Name) -> [CGFloat] {
    var out: [CGFloat] = []
    NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
      let c = color.usingColorSpace(.sRGB)!
      out = [c.redComponent, c.greenComponent, c.blueComponent]
    }
    return out
  }

  @Test func theTerminalCursorIsTheInputBlue() {
    let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    view.appearance = NSAppearance(named: .darkAqua)
    view.applyCursorColor()
    let expected = rgb(NSColor(SwiftUI.Color.humanInput), .darkAqua)
    let actual = rgb(view.caretColor, .darkAqua)
    for (a, e) in zip(actual, expected) { #expect(abs(a - e) < 0.01) }
  }

  @Test func theSharingIconIsWhiteOnTheDarkChipAndTheAccentOnTheLightOne() {
    let icon = NSColor(SwiftUI.Color.onHumanInput)
    #expect(rgb(icon, .darkAqua) == [1, 1, 1])
    #expect(rgb(icon, .aqua) != [1, 1, 1])
  }

  @Test func aClickOnAnUnselectedRowIsTheOnlyOneThatSkipsFocus() {
    let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    table.addTableColumn(NSTableColumn(identifier: .init("c")))
    let source = Rows()
    table.dataSource = source
    table.reloadData()
    table.selectRowIndexes([0], byExtendingSelection: false)
    let row0 = NSPoint(x: 10, y: table.rect(ofRow: 0).midY)
    let row1 = NSPoint(x: 10, y: table.rect(ofRow: 1).midY)
    // Transcript active (the list isn't the first responder): only an unselected row refuses.
    #expect(!SidebarClickFocus.shouldRefuseFocus(table, at: row0, listFocused: false))
    #expect(SidebarClickFocus.shouldRefuseFocus(table, at: row1, listFocused: false))
    #expect(
      !SidebarClickFocus.shouldRefuseFocus(
        table, at: NSPoint(x: 10, y: 5000), listFocused: false))
    // Explorer active: no click refuses, so the list keeps the focus.
    #expect(!SidebarClickFocus.shouldRefuseFocus(table, at: row0, listFocused: true))
    #expect(!SidebarClickFocus.shouldRefuseFocus(table, at: row1, listFocused: true))
  }

  private final class Rows: NSObject, NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int { 3 }
  }
}
