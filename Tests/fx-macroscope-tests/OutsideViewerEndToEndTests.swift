import AppKit
import Foundation
import MacsShared
import MacsSharedSwiftUI
import MicroProtocol
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// Viewer sessions end to end: a window over the installed fx-macroharness (1.0.0 or
/// later), which runs the installed fx-microtoolbox's view-file process for each
/// viewer, over a scratch macrospace made here. Nothing stands in: the frames are the
/// real ones, and each format's view is given what arrived.
///
/// Host only: the view-file process puts itself in a sandbox, which the test sandbox
/// doesn't allow, and the web view and PDFKit need the host too.
@MainActor
@Suite(
  .serialized,
  .enabled(if: outsideTestsEnabled, "runs the installed harness; run via swift-test-outside"))
final class OutsideViewerEndToEndTests {
  let root: URL
  let ms: URL
  private var models: [AppModel] = []

  init() throws {
    let fm = FileManager.default
    // The real path (`/private/var/…`, which Foundation's own resolving leaves as
    // `/var/…`): the rules' `$/` is matched against what the kernel sees.
    let temporary = realpath(fm.temporaryDirectory.path, nil).map { pointer -> String in
      defer { free(pointer) }
      return String(cString: pointer)
    }
    root = URL(fileURLWithPath: try #require(temporary))
      .appendingPathComponent("macs-viewer-e2e-\(UUID().uuidString)")
    ms = root.appendingPathComponent("ms")
    for folder in [".macrospace", "ms/.microspace", "ms/docs/img", "ms/secret"] {
      try fm.createDirectory(
        at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
    try write("format = \"fx-macrospace-config\"\nversion = 2\n", ".macrospace/config.toml")
    try write(
      """
      format = "fx-microspace-config"
      version = 2

      [toolbox]
      rules = [
          { action = "deny",  op = "files-*",    path = "$/secret/" },
          { action = "allow", op = "files-read", path = "$/" },
      ]

      """, "ms/.microspace/config.toml")
    try write(
      #"<!doctype html><html><head><title>Page</title><link rel="stylesheet" href="style.css"></head><body><h1>Hello</h1><img src="img/dot.png"><img src="../top.png"><img src="../secret/key.png"><img src="../../outside.png"><script>document.title = "Ran"</script></body></html>"#,
      "ms/docs/page.html")
    try write("body { margin: 7px; }", "ms/docs/style.css")
    try write(
      "---\ntitle: Notes\n---\n\n# Notes\n\n- [x] done\n\n![dot](img/dot.png)\n", "ms/docs/notes.md"
    )
    try write(
      #"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><rect width="200" height="100" fill="teal"/></svg>"#,
      "ms/docs/art.svg")
    let png = ViewerFixtures.image(width: 24, height: 12)
    for path in ["ms/docs/img/dot.png", "ms/top.png", "ms/secret/key.png", "outside.png"] {
      try png.write(to: root.appendingPathComponent(path))
    }
    try ViewerFixtures.pdf(pages: 3).write(to: root.appendingPathComponent("ms/docs/report.pdf"))
    try ViewerFixtures.image(width: 20, height: 20, type: .gif, frames: 3)
      .write(to: root.appendingPathComponent("ms/docs/spin.gif"))
    try write("col,val\na,1\n", "ms/docs/table.csv")
  }

  deinit {
    try? FileManager.default.removeItem(at: root)
  }

  private func write(_ text: String, _ path: String) throws {
    try Data(text.utf8).write(to: root.appendingPathComponent(path))
  }

  /// Waits (up to `seconds`) for `condition`.
  private func wait(_ what: String, seconds: Double = 15, _ condition: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !condition() {
      if Date() > end {
        Issue.record("timed out waiting for \(what)")
        throw CancellationError()
      }
      try await Task.sleep(for: .milliseconds(25))
    }
  }

  /// A window on the scratch macrospace over the installed harness, once it offers
  /// viewers.
  private func window() async throws -> AppModel {
    let model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) },
      notifier: FakeAttentionNotifier())
    model.makeHarness = { WindowHarness(root: $0) }
    model.openTestMacrospace(root.path, microspaces: [ms.path])
    try #require(model.windowHarness).start()
    models.append(model)
    try await wait("the harness's hello to list viewers", seconds: 30) { model.offersViewers }
    return model
  }

  /// Closes a window: its harness stops, and is given time to go.
  private func close(_ model: AppModel) async {
    let pids = model.shutDown(.quit)
    for _ in 0..<200 where pids.contains(where: { kill($0, 0) == 0 }) {
      try? await Task.sleep(for: .milliseconds(25))
    }
  }

  /// Opens `path` and waits for its first state. With `keep`, another window selects it too,
  /// so that opening the next file doesn't close it (103321: selecting another row closes
  /// the viewer left behind, unless another window, a strip column or an editor holds the file).
  private func open(_ path: String, in model: AppModel, keep: Bool = false) async throws
    -> ViewerSession
  {
    #expect(model.openViewer(of: ms.appendingPathComponent(path)))
    let viewer = try #require(model.selectedViewer)
    if keep {
      let other = model.addWindow()
      model.within(other) { model.selectViewer(viewer.id) }
    }
    #expect(viewer.path == path)
    // An ok state comes a frame before the file it is about (`.state`, then `.content`).
    try await wait("\(path)'s first state") {
      guard let state = viewer.document.state else { return false }
      return state != .ok || viewer.document.file != nil
    }
    return viewer
  }

  private func bytes(_ path: String) throws -> Data {
    try Data(contentsOf: ms.appendingPathComponent(path))
  }

  private func script(_ controller: ViewerWebController, _ source: String) async -> Any? {
    await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
      controller.webView.evaluateJavaScript(source) { result, _ in
        nonisolated(unsafe) let result = result
        done.resume(returning: result)
      }
    }
  }

  /// A web view fed as the app's is (`WebViewerView.answer`), showing the viewer's
  /// reading.
  private func webView(of viewer: ViewerSession) async throws -> ViewerWebController {
    let rules = root.appendingPathComponent("rules")
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    let controller = ViewerWebController(rulesDirectory: rules) {
      [document = viewer.document, path = viewer.path] url in
      await WebViewerView.answer(url, from: document, at: path)
    }
    controller.webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    var loaded = false
    controller.onLoaded = { loaded = true }
    controller.show(document: viewer.path, revision: try #require(viewer.document.file).seq)
    try await wait("the page to load") { loaded || controller.failure != nil }
    #expect(controller.failure == nil)
    return controller
  }

  // MARK: The formats

  @Test func eachFormatArrivesAndIsDrawn() async throws {
    let model = try await window()
    defer { _ = model.shutDown(.quit) }

    // PDF.
    let pdf = try await open("docs/report.pdf", in: model, keep: true)
    #expect(pdf.document.state == .ok)
    #expect(pdf.document.file?.data == (try bytes("docs/report.pdf")), "the file's own bytes")
    #expect(pdf.format == .pdf)
    let pages = PDFViewerController()
    pages.pdfView.frame = NSRect(x: 0, y: 0, width: 400, height: 500)
    let pdfFile = try #require(pdf.document.file)
    #expect(pages.show(pdfFile.data))
    #expect(pages.pageCount == 3)

    // An image, animated.
    let gif = try await open("docs/spin.gif", in: model, keep: true)
    #expect(gif.format == .image)
    #expect(gif.document.file?.mediaType == "image/gif")
    let gifFile = try #require(gif.document.file)
    let image = try #require(ViewerImage.decode(gifFile.data))
    #expect(image.isAnimated)
    #expect(image.sizeText == "20 × 20")

    // SVG, in the web view.
    let svg = try await open("docs/art.svg", in: model, keep: true)
    #expect(svg.format == .svg)
    #expect(svg.document.file?.mediaType == "image/svg+xml")
    let drawing = try await webView(of: svg)
    #expect(await script(drawing, "document.documentElement.localName") as? String == "svg")

    // Markdown.
    let notes = try await open("docs/notes.md", in: model, keep: true)
    #expect(notes.format == .markdown)
    let text = String(decoding: try #require(notes.document.file).data, as: UTF8.self)
    let blocks = MarkdownBlocks.parseDocument(text)
    #expect(blocks.count >= 4, "front matter, heading, list, image")
    let asked = await notes.document.resource("img/dot.png")
    let dot = try #require(asked, "its image, through the session")
    #expect(dot.data == (try bytes("docs/img/dot.png")))
    #expect(dot.mediaType == "image/png")

    // Anything else: Quick Look's copy is what was sent.
    let csv = try await open("docs/table.csv", in: model, keep: true)
    #expect(csv.format == .other)
    #expect(csv.document.file?.data == (try bytes("docs/table.csv")))

    // Each has its row, at its file's folder.
    let names = model.sidebarItems.compactMap { item -> String? in
      if case .viewer(let id) = item.kind { return model.viewer(id)?.name }
      return nil
    }
    #expect(names == ["art.svg", "notes.md", "report.pdf", "spin.gif", "table.csv"])
    #expect(
      model.sidebarItems.contains {
        if case .directory(let node) = $0.kind { node.name == "docs" } else { false }
      })
  }

  @Test func anHtmlPageIsServedThroughTheSessionWithNothingElseInReach() async throws {
    let model = try await window()
    defer { _ = model.shutDown(.quit) }
    let page = try await open("docs/page.html", in: model)
    #expect(page.format == .html)
    let web = try await webView(of: page)

    #expect(await script(web, "document.title") as? String == "Page", "its script didn't run")
    #expect(
      await script(web, "getComputedStyle(document.body).marginLeft") as? String == "7px",
      "its stylesheet came through the session")
    let widths = await script(web, "Array.from(document.images).map(i => i.naturalWidth)") as? [Int]
    #expect(
      widths == [24, 24, 0, 0],
      "its folder's and its microspace's images drew; the denied one and the one outside didn't")

    // The refusals, as the process words them.
    let denied = await withCheckedContinuation { done in
      page.document.resource("../secret/key.png") { done.resume(returning: $0) }
    }
    guard case .failure(let refusal) = denied else {
      Issue.record("a denied file was served")
      return
    }
    #expect(refusal.reason == .refused)
    #expect(refusal.detail.rule?.contains("deny") == true, "\(refusal.detail)")
    let outside = await withCheckedContinuation { done in
      page.document.resource("../../outside.png") { done.resume(returning: $0) }
    }
    guard case .failure(let out) = outside else {
      Issue.record("a file outside the microspace was served")
      return
    }
    #expect(out.reason == .refused)
    #expect(out.detail.message == "outside the microspace")
  }

  // MARK: The file changing

  @Test func aChangeReloadsADeletionSaysSoAndTheFileComingBackShowsAgain() async throws {
    let model = try await window()
    defer { _ = model.shutDown(.quit) }
    let page = try await open("docs/page.html", in: model)
    let web = try await webView(of: page)
    let first = try #require(page.document.file).seq

    // The file changes: a new reading, and the page reloads where it was.
    try write(
      #"<!doctype html><html><head><title>Two</title></head><body><div style="height: 6000px">two</div></body></html>"#,
      "ms/docs/page.html")
    try await wait("the new reading") { (page.document.file?.seq ?? first) != first }
    #expect(page.document.file?.data == (try bytes("docs/page.html")))
    var loaded = false
    web.onLoaded = { loaded = true }
    web.show(document: page.path, revision: try #require(page.document.file).seq)
    try await wait("the reload") { loaded }
    #expect(await script(web, "document.title") as? String == "Two")
    _ = await script(web, "window.scrollTo(0, 1500)")

    let second = try #require(page.document.file).seq
    try write(
      #"<!doctype html><html><head><title>Three</title></head><body><div style="height: 6000px">three</div></body></html>"#,
      "ms/docs/page.html")
    try await wait("the third reading") { (page.document.file?.seq ?? second) != second }
    loaded = false
    web.show(document: page.path, revision: try #require(page.document.file).seq)
    try await wait("the second reload") { loaded }
    #expect(await script(web, "document.title") as? String == "Three")
    #expect(await script(web, "window.scrollY") as? Int == 1500, "where it was")

    // Deleted: the viewer stays, says so, and its row greys.
    try FileManager.default.removeItem(at: ms.appendingPathComponent("docs/page.html"))
    try await wait("the file to be missed") { page.document.state == .missing }
    #expect(model.viewer(page.id) != nil, "a deleted file doesn't close its viewer")
    #expect(page.isMissing)
    let gone = ViewerPresentation.notice(.missing, detail: page.document.detail)
    #expect(gone.title == "File removed")

    // Back again: shown again.
    try write("<!doctype html><title>Back</title>", "ms/docs/page.html")
    try await wait("the file to come back") { page.document.state == .ok }
    #expect(page.document.file?.data == (try bytes("docs/page.html")))
  }

  // MARK: What can't be shown

  @Test func whatCantBeShownSaysWhy() async throws {
    let model = try await window()
    defer { _ = model.shutDown(.quit) }

    // A file that was never there can't be dropped or chosen, but a transcript's link
    // can name one.
    let absent = try #require(model.openViewer(path: "docs/never.md", in: MicroSpace(url: ms).id))
    try await wait("the absent file's state") { absent.document.state != nil }
    #expect(absent.document.state == .missing)
    #expect(
      ViewerPresentation.notice(.missing, detail: absent.document.detail).title == "No such file")

    let secret = try await open("secret/key.png", in: model)
    #expect(secret.document.state == .refused)
    #expect(secret.document.file == nil)
    #expect(secret.document.detail.rule?.contains("deny") == true, "\(secret.document.detail)")
    let refused = ViewerPresentation.notice(.refused, detail: secret.document.detail)
    #expect(refused.text == "the sandbox rules refuse this file")

    // Over the cap: a sparse file, so nothing that size is written.
    let big = ms.appendingPathComponent("docs/big.bin")
    FileManager.default.createFile(atPath: big.path, contents: nil)
    let handle = try FileHandle(forWritingTo: big)
    try handle.truncate(atOffset: 51 * 1024 * 1024)
    try handle.close()
    let large = try await open("docs/big.bin", in: model)
    #expect(large.document.state == .tooLarge)
    #expect(large.document.detail.size == 51 * 1024 * 1024)
    #expect(large.document.detail.cap == 50 * 1024 * 1024)
    #expect(
      ViewerPresentation.notice(.tooLarge, detail: large.document.detail).text.contains("53.5 MB"))

    // A file outside every microspace is refused at the start: an alert, and no row.
    let outside = root.appendingPathComponent("outside.png")
    #expect(
      !model.openViewer(of: outside), "not offered: it is in none of the window's microspaces")
  }

  // MARK: Opening again, closing, and the next harness

  @Test func aSecondOpenShowsTheSameViewerAndOnlyClosingEndsIt() async throws {
    let model = try await window()
    let pdf = try await open("docs/report.pdf", in: model, keep: true)
    let svg = try await open("docs/art.svg", in: model, keep: true)
    #expect(model.macroWindow.selectedViewerID == svg.id)

    // Opened again: the one it has, brought forward; nothing new.
    #expect(model.openViewer(of: ms.appendingPathComponent("docs/report.pdf")))
    #expect(model.macroWindow.selectedViewerID == pdf.id)
    #expect(model.viewers.count == 2)

    // The ✕: stopped, and forgotten by the harness.
    model.closeViewer(svg.id)
    #expect(model.viewers.map(\.id) == [pdf.id])
    let remembered = root.appendingPathComponent(".macrospace/harness.local.json")
    try await wait("the harness to forget the closed viewer") {
      let text = (try? String(contentsOf: remembered, encoding: .utf8)) ?? ""
      return text.contains("report.pdf") && !text.contains("art.svg")
    }

    // The window closes (its harness stops): the viewer left open is not stopped, so
    // the next harness opens it again, and the next window finds it and shows it.
    await close(model)
    let next = try await window()
    defer { _ = next.shutDown(.quit) }
    try await wait("the reopened viewer's row") { next.viewers.count == 1 }
    let again = try #require(next.viewers.first)
    #expect(again.path == "docs/report.pdf")
    #expect(next.macroWindow.selectedViewerID == nil, "one it didn't open isn't selected")
    try await wait("the content, asked for after attaching") { again.document.file != nil }
    #expect(again.document.file?.data == (try bytes("docs/report.pdf")))

    // Opening it here shows that one, not another.
    #expect(next.openViewer(of: ms.appendingPathComponent("docs/report.pdf")))
    #expect(next.macroWindow.selectedViewerID == again.id)
    #expect(next.viewers.count == 1)
  }
}
