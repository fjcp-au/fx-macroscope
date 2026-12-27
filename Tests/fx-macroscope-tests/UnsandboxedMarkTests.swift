import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import Testing

@testable import fx_macroscope

/// The unsandboxed shell's yellow triangle follows its name in every place a shell's name
/// is shown, from one place (`UnsandboxedMark`, macs-16): the list's row, a tab, the
/// label and a slot's header. The cog before the name keeps its colours and has no badge.
@MainActor
struct UnsandboxedMarkTests {
  private func tab(shell name: String) -> PanelTabView.Model {
    PanelTabStrip.slotModel(
      title: "engineer · \(name)", shell: ShellPlace(owner: UUID(), name: name), isSelected: true,
      popOut: nil, close: {}, select: {})
  }

  @Test func onlyTheUnsandboxedShellHasTheMark() {
    #expect(UnsandboxedMark.after(shell: HarnessShell.unsandboxedName) == UnsandboxedMark.symbol)
    #expect(UnsandboxedMark.after(shell: "1") == nil)
    #expect(ListNameMarks.unsandboxedSymbol == UnsandboxedMark.symbol, "the list's row takes it from here")
    #expect(ListNameMarks.unsandboxedHelp == UnsandboxedMark.help)
  }

  @Test func aShellsTabKeepsTheCogAndPutsTheTriangleAfterTheName() {
    let unsandboxed = tab(shell: HarnessShell.unsandboxedName)
    #expect(unsandboxed.symbol == SidebarSymbols.shell, "the cog, not the triangle")
    #expect(unsandboxed.mark == UnsandboxedMark.symbol)
    let sandboxed = tab(shell: "1")
    #expect(sandboxed.symbol == SidebarSymbols.shell)
    #expect(sandboxed.mark == nil)
  }

  @Test func theTabDrawsTheTriangleAfterItsNameInYellow() {
    let view = PanelTabView(tab(shell: HarnessShell.unsandboxedName))
    view.frame = CGRect(x: 0, y: 0, width: 240, height: 28)
    view.place(content: view.bounds, close: .zero, popOut: .zero)
    view.layout()
    let mark = view.markImageView
    #expect(!mark.isHidden)
    #expect(mark.frame.minX >= view.titleView.frame.maxX, "after the name")
    #expect(view.iconView.frame.maxX <= view.titleView.frame.minX, "the cog before it")
    #expect(mark.contentTintColor == UnsandboxedMark.color)
    #expect((view.iconView as? NSImageView)?.contentTintColor == .secondaryLabelColor, "the cog's own colour")
  }

  @Test func aSandboxedTabHasNoMark() {
    let view = PanelTabView(tab(shell: "1"))
    view.frame = CGRect(x: 0, y: 0, width: 240, height: 28)
    view.place(content: view.bounds, close: .zero, popOut: .zero)
    view.layout()
    #expect(view.markImageView.isHidden)
  }

  @Test func theMarkStaysWhenTheTabNarrows() throws {
    let narrow = TabGroupLayout(
      room: CGRect(x: 0, y: 0, width: 60, height: 20), icon: CGSize(width: 14, height: 14),
      name: CGSize(width: 120, height: 16), mark: CGSize(width: 14, height: 14),
      progress: CGSize(width: 20, height: 4))
    #expect(narrow.progress == nil && narrow.icon == nil)
    let mark = try #require(narrow.mark)
    #expect(mark.minX >= narrow.name.maxX)
    #expect(mark.maxX <= 60, "inside the room")
  }
}
