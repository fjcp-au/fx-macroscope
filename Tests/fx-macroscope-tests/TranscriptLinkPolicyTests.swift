import Foundation
import MacsModel
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A transcript's written link goes through the link policy (205003): a `.command` is
/// shown in Finder and an `fx-macroscope:` link refused, never opened; a web address and
/// a document open; a file of the window's microspaces opens in its viewer.
@MainActor
struct TranscriptLinkPolicyTests {
  @MainActor final class Recorder {
    var opened: [URL] = []
    var openedBehind: [URL] = []
    var revealed: [URL] = []
    var refused = 0
    var viewed: [URL] = []
    var viewedClicks: [LinkClick] = []

    var opener: LinkOpener {
      LinkOpener(
        open: { [unowned self] in opened.append($0) },
        openBehind: { [unowned self] in openedBehind.append($0) },
        reveal: { [unowned self] in revealed.append($0) },
        refuse: { [unowned self] in refused += 1 })
    }

    func links(viewing files: Set<String>) -> ViewerLinks {
      var links = ViewerLinks(
        offered: { true }, editorsOffered: { true },
        open: { [unowned self] file, click, _ in
          viewed.append(file)
          viewedClicks.append(click)
        },
        reveal: { _ in }, revealEditor: { _ in })
      links.isViewerFile = { files.contains($0.path) }
      return links
    }
  }

  let scratch: ScratchDir
  let recorder = Recorder()

  init() throws { scratch = try ScratchDir() }

  private func follow(
    _ link: String, viewing files: Set<String> = [], click: LinkClick = .plain
  ) {
    StaticTranscriptController.followURL(
      link, base: scratch.url, links: recorder.links(viewing: files), click: click,
      opener: recorder.opener)
  }

  @Test func aFileURLToACommandIsRevealedNeverOpened() throws {
    let file = try scratch.file("x.command")
    follow(file.absoluteString)
    #expect(recorder.opened.isEmpty)
    #expect(recorder.revealed.map(\.path) == [file.path])
  }

  @Test func aRelativeLinkToACommandIsRevealedNeverOpened() throws {
    let file = try scratch.file("x.command")
    follow("x.command")
    #expect(recorder.opened.isEmpty)
    #expect(recorder.revealed.map(\.path) == [file.path])
  }

  @Test func theAppsOwnSchemeIsRefused() {
    follow("fx-macroscope://open?path=/tmp")
    follow("ssh://host")
    #expect(recorder.opened.isEmpty)
    #expect(recorder.refused == 2)
  }

  @Test func aWebAddressAndADocumentOpen() throws {
    let file = try scratch.file("notes.txt")
    follow("https://example.com/a")
    LinkPolicy.withTestTypes { follow(file.absoluteString) }
    #expect(recorder.opened.count == 2)
    #expect(recorder.opened.first?.absoluteString == "https://example.com/a")
    #expect(recorder.opened.last?.path == file.path)
  }

  @Test func aWindowFileOpensInItsViewer() throws {
    let file = try scratch.file("x.command")
    follow("x.command", viewing: [file.path])
    #expect(recorder.viewed.map(\.path) == [file.path])
    #expect(recorder.opened.isEmpty)
    #expect(recorder.revealed.isEmpty)
  }

  // MARK: - ⌘-clicks (045514): the keys pick where, the policy still picks what

  @Test func aCommandClickedCommandIsRevealedNeverOpened() throws {
    let file = try scratch.file("x.command")
    follow(file.absoluteString, click: .contentPanel(focus: false))
    #expect(recorder.revealed.map(\.path) == [file.path])
    #expect(recorder.opened.isEmpty)
    #expect(recorder.openedBehind.isEmpty)
    #expect(recorder.viewed.isEmpty)
  }

  @Test func aCommandClickedWebLinkOpensBehind() {
    follow("https://example.com/", click: .contentPanel(focus: false))
    #expect(recorder.openedBehind.map(\.absoluteString) == ["https://example.com/"])
    #expect(recorder.opened.isEmpty)
  }

  @Test func aCommandClickedWindowFileGoesToAColumnWithItsClick() throws {
    let file = try scratch.file("x.command")
    follow("x.command", viewing: [file.path], click: .contentPanel(focus: false))
    #expect(recorder.viewed.map(\.path) == [file.path])
    #expect(recorder.viewedClicks.map(\.activatesOtherApp) == [false])
    #expect(recorder.opened.isEmpty)
    #expect(recorder.openedBehind.isEmpty)
    #expect(recorder.revealed.isEmpty)
  }
}
