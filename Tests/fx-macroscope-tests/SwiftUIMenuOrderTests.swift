import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// The SwiftUI right-click menus' order (macs-34, fx-agents-arch's right-click menus design,
/// step 6): the shell column's header and the Favourites column's own items, read through
/// their static lists. A favourite's plan is `FavouriteMenuTests`'.
@MainActor
@Suite("SwiftUI menu order")
struct SwiftUIMenuOrderTests {
  // MARK: The shell column's header

  private func shell(running: Bool, text: String = "cargo test") -> HarnessShell {
    HarnessShell(
      name: "2", busy: running,
      command: HarnessShellCommand(
        id: "c1", text: text, state: running ? .running : .finished,
        started: Date(timeIntervalSince1970: 1_800_000_000), status: running ? nil : 0))
  }

  private func header(
    shell: HarnessShell?, showInSide: Bool = true, popOut: Bool = true, closeShell: Bool = true
  ) -> ShellHeader {
    ShellHeader(
      agent: "macs/engineer", name: "2", shell: shell,
      showInSide: showInSide ? {} : nil, stop: {}, closeShell: closeShell ? {} : nil,
      popOut: popOut ? {} : nil, moveShell: popOut ? {} : nil)
  }

  @Test func aRunningShellsHeaderRunsOpenThenRunThenCopyThenClose() {
    #expect(
      ShellHeader.contextItems(for: header(shell: shell(running: true))) == [
        [.openInContentPanel, .openInNewWindow], [.stopNow], [.copyCommand], [.closeShell],
      ])
  }

  @Test func theHeadersTitlesAreTheMenuBars() {
    let titles = ShellHeader.contextItems(for: header(shell: shell(running: true)))
      .map { $0.map(ShellHeader.title(of:)) }
    #expect(
      titles == [
        [AppModel.openInContentPanelTitle, AppModel.openInNewWindowTitle],
        [ShellCommandLook.stopTitle], [ShellCommandLook.copyTitle],
        [SlotHeader.closeShellTitle],
      ])
    #expect(titles[0] == ["Open in Content Panel", "Open in New Window"], "the menus redesign's titles (macs-23)")
    #expect(titles[1][0] == "Stop Now")
  }

  @Test func whatCantActIsLeftOutWithItsGroup() {
    // An ended command can't stop but can be copied; a slot has no Open in Content Panel.
    #expect(
      ShellHeader.contextItems(for: header(shell: shell(running: false), showInSide: false))
        == [[.openInNewWindow], [.copyCommand], [.closeShell]])
    // Shell 1, idle, in a slot that can't pop out: nothing to run, nothing to close.
    #expect(
      ShellHeader.contextItems(
        for: header(shell: nil, showInSide: false, popOut: false, closeShell: false)) == [])
    // A closed shell in the main column keeps its open group alone.
    #expect(
      ShellHeader.contextItems(for: header(shell: nil, popOut: false, closeShell: false))
        == [[.openInContentPanel]])
  }

  @Test func commandsGroupInRankOrderOnceEach() {
    #expect(
      RowCommand.groups([.closeShell, .copyCommand, .openInNewWindow, .stopNow, .copyCommand])
        == [[.openInNewWindow], [.stopNow], [.copyCommand], [.closeShell]])
    #expect(RowCommand.groups([]) == [])
  }

  // MARK: The Favourites column's own items

  private func own(
    _ kind: AppModel.FavouriteRow.Kind, macromail: Bool = true, pace: Bool = true
  ) -> FavouritesColumnView.OwnItems? {
    FavouritesColumnView.ownItems(for: kind, macromailHasItems: macromail, paceCanChange: pace)
  }

  @Test func macromailAndThePacerKeepTheirOwnItems() {
    #expect(own(.place(.macromail)) == .macromail)
    #expect(own(.place(.pacer)) == .pace)
  }

  @Test func whatCantActHasNoOwnItems() {
    let folder = AppModel.Favourite(
      key: "docs", name: "docs", url: URL(filePath: "/tmp/macrospace/docs"))
    #expect(own(.place(.macromail), macromail: false) == nil)
    #expect(own(.place(.pacer), pace: false) == nil)
    #expect(own(.place(.audit)) == nil)
    #expect(own(.place(.resuming)) == nil)
    #expect(own(.folder(folder)) == nil, "a folder's items are its row's plan")
    #expect(own(.agent(name: "macs/engineer", session: nil)) == nil)
  }
}
