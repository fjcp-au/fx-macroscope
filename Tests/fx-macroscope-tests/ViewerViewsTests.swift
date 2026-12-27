import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MacsShared
import MacsSharedSwiftUI
import MicroProtocol
import Network
import PDFKit
import Testing
import UniformTypeIdentifiers
import MacsTestSupport

@testable import fx_macroscope

/// Files made for the viewers' tests.
@MainActor
enum ViewerFixtures {
  /// A PDF of `pages` pages, each saying `Page <n>` and `words`.
  static func pdf(pages: Int, words: String = "needle") -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 300, height: 400)
    guard let consumer = CGDataConsumer(data: data),
      let context = CGContext(consumer: consumer, mediaBox: &box, nil)
    else { return Data() }
    for page in 1...pages {
      context.beginPDFPage(nil)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      NSAttributedString(
        string: "Page \(page) \(words)", attributes: [.font: NSFont.systemFont(ofSize: 18)]
      ).draw(at: NSPoint(x: 30, y: 300))
      NSGraphicsContext.restoreGraphicsState()
      context.endPDFPage()
    }
    context.closePDF()
    return data as Data
  }

  private static func frame(width: Int, height: Int, grey: CGFloat) -> CGImage? {
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.setFillColor(CGColor(gray: grey, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  /// An image file of `type` with `frames` frames.
  static func image(width: Int, height: Int, type: UTType = .png, frames: Int = 1) -> Data {
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, type.identifier as CFString, frames, nil)
    else { return Data() }
    for index in 0..<frames {
      guard let image = frame(width: width, height: height, grey: CGFloat(index) / 2) else {
        return Data()
      }
      CGImageDestinationAddImage(destination, image, nil)
    }
    return CGImageDestinationFinalize(destination) ? data as Data : Data()
  }
}

/// The native viewers' own parts, from files made here: what needs no window server
/// beyond AppKit's views, so it runs in the sandbox too.
@MainActor
@Suite(.serialized)
struct ViewerViewsTests {
  // MARK: Images

  @Test func anImageIsDecodedWithItsPixelSize() throws {
    let image = try #require(ViewerImage.decode(ViewerFixtures.image(width: 640, height: 480)))
    #expect(image.pixelWidth == 640)
    #expect(image.pixelHeight == 480)
    #expect(image.sizeText == "640 × 480")
    #expect(!image.isAnimated)
    // What was drawn from it, by the size `decode` gives it: a representation's
    // `pixelsWide` follows the main screen's backing scale (doubled on a Retina one).
    #expect(image.image.size.width == 640, "not downsampled")
  }

  @Test func eachStillFormatIsRead() throws {
    for type in [UTType.png, .jpeg, .tiff, .heic, .gif] {
      let data = ViewerFixtures.image(width: 32, height: 16, type: type)
      // The sandbox has no HEIC encoder; the host's run covers it.
      if data.isEmpty, type == .heic, !outsideTestsEnabled { continue }
      try #require(!data.isEmpty, "couldn't make a \(type.identifier)")
      let image = try #require(ViewerImage.decode(data), "\(type.identifier)")
      #expect(image.pixelWidth == 32, "\(type.identifier)")
      #expect(!image.isAnimated)
    }
  }

  @Test func aHugeStillIsDownsampledForDisplayAndKeepsItsOwnSize() throws {
    let data = ViewerFixtures.image(width: 3000, height: 1500)
    let image = try #require(ViewerImage.decode(data, limit: 1000))
    #expect(image.pixelWidth == 3000, "the file's own size is what's shown")
    #expect(image.pixelHeight == 1500)
    #expect(image.image.size == NSSize(width: 1000, height: 500))
  }

  @Test func anAnimatedGifIsKeptWholeToPlay() throws {
    let data = ViewerFixtures.image(width: 20, height: 20, type: .gif, frames: 3)
    let image = try #require(ViewerImage.decode(data))
    #expect(image.isAnimated)
    let rep = try #require(image.image.representations.first as? NSBitmapImageRep)
    #expect(rep.value(forProperty: .frameCount) as? Int == 3)
  }

  @Test func whatIsntAnImageIsntDecoded() {
    #expect(ViewerImage.decode(Data("not an image".utf8)) == nil)
    #expect(ViewerImage.decode(Data()) == nil)
  }

  @Test func anImageFitsThePaneUntilZoomedAndAReloadKeepsTheZoom() throws {
    let controller = ImageViewerController()
    controller.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
    #expect(controller.show(ViewerFixtures.image(width: 4000, height: 2000)))
    let size = try #require(controller.scrollView.documentView).frame.size
    #expect(size.width == size.height * 2)
    let fitted = min(500 / size.width, 500 / size.height, 1)
    #expect(controller.fits)
    #expect(abs(controller.magnification - fitted) < 0.001)

    // The pane resizes: it is fitted again.
    controller.scrollView.frame = NSRect(x: 0, y: 0, width: 250, height: 500)
    controller.zoomToFit()
    #expect(abs(controller.magnification - min(250 / size.width, 1)) < 0.001)

    controller.zoomIn()
    #expect(!controller.fits)
    let chosen = controller.magnification
    #expect(chosen > min(250 / size.width, 1))

    // A new reading, the same size and another: the zoom stays his.
    #expect(controller.show(ViewerFixtures.image(width: 4000, height: 2000)))
    #expect(abs(controller.magnification - chosen) < 0.001)
    #expect(controller.show(ViewerFixtures.image(width: 1000, height: 3000)))
    #expect(abs(controller.magnification - chosen) < 0.001)
    #expect(controller.shown?.sizeText == "1000 × 3000")

    controller.actualSize()
    #expect(controller.magnification == 1)
    #expect(!controller.show(Data("gone bad".utf8)), "an unreadable reading says so")
  }

  @Test func aSmallImageIsntBlownUpToFit() {
    let controller = ImageViewerController()
    controller.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
    controller.show(ViewerFixtures.image(width: 16, height: 16))
    #expect(controller.magnification == 1)
  }

  // MARK: Quick Look's copies

  @Test func aCopyIsWrittenUnderItsOwnNameAndGoesWithItsViewer() throws {
    let before = ViewerCopies.directory
    defer { ViewerCopies.directory = before }
    ViewerCopies.directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("macs-copies-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ViewerCopies.directory) }
    let id = UUID()
    let url = try #require(ViewerCopies.write(Data("one".utf8), name: "report.docx", for: id))
    #expect(url.lastPathComponent == "report.docx")
    #expect(url.path.hasPrefix(ViewerCopies.directory.path))
    #expect(try Data(contentsOf: url) == Data("one".utf8))
    let again = try #require(ViewerCopies.write(Data("two".utf8), name: "report.docx", for: id))
    #expect(again == url, "a new reading replaces the copy in place")
    #expect(try Data(contentsOf: url) == Data("two".utf8))
    let other = try #require(ViewerCopies.write(Data("x".utf8), name: "report.docx", for: UUID()))
    #expect(other != url, "each viewer has its own")
    ViewerCopies.remove(for: id)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(FileManager.default.fileExists(atPath: other.path))
  }

  // MARK: Words

  @Test func eachFormatHasItsIcon() {
    let symbols = ViewerFormat.allCases.map(ViewerPresentation.symbol)
    #expect(Set(symbols).count == ViewerFormat.allCases.count)
    for symbol in symbols {
      #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
    }
  }

  @Test func eachStateSaysWhatsWrong() {
    let missing = ViewerPresentation.notice(.missing, detail: ViewerDetail())
    #expect(missing.title == "File removed")
    let never = ViewerPresentation.notice(.missing, detail: ViewerDetail(message: "No such file"))
    #expect(never.title == "No such file", "the process says which")
    let refused = ViewerPresentation.notice(
      .refused, detail: ViewerDetail(message: "Denied by the rules", rule: "deny secrets/**"))
    #expect(refused.text == "Denied by the rules")
    let large = ViewerPresentation.notice(
      .tooLarge, detail: ViewerDetail(size: 61_000_000, cap: 50 * 1024 * 1024))
    #expect(large.title == "Too large to show")
    #expect(large.text.contains("61 MB"))
    #expect(large.text.contains(ViewerPresentation.size(50 * 1024 * 1024)))
    let error = ViewerPresentation.notice(.error, detail: ViewerDetail(message: "I/O error"))
    #expect(error.text == "I/O error")
    for symbol in [missing.symbol, refused.symbol, large.symbol, error.symbol] {
      #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
    }
  }
}

/// The PDF view, which the sandbox can't make (PDFKit traps there).
@MainActor
@Suite(
  .serialized,
  .enabled(if: outsideTestsEnabled, "PDFKit needs the host; run via swift-test-outside"))
struct OutsideViewerPDFTests {
  @Test func aPdfShowsItsPagesAndAReloadKeepsThePageAndTheZoom() throws {
    let controller = PDFViewerController()
    controller.pdfView.frame = NSRect(x: 0, y: 0, width: 400, height: 500)
    #expect(controller.show(ViewerFixtures.pdf(pages: 3)))
    #expect(controller.pageCount == 3)
    #expect(controller.pageIndex == 0)

    controller.go(toPage: 2)
    #expect(controller.pageIndex == 2)
    controller.pdfView.autoScales = false
    controller.pdfView.scaleFactor = 1.5

    #expect(controller.show(ViewerFixtures.pdf(pages: 5)))
    #expect(controller.pageCount == 5)
    #expect(controller.pageIndex == 2, "the page it was on")
    #expect(abs(controller.pdfView.scaleFactor - 1.5) < 0.001, "the zoom it was at")

    // The page it was on is gone: the last one there is.
    #expect(controller.show(ViewerFixtures.pdf(pages: 2)))
    #expect(controller.pageIndex == 1)
    #expect(!controller.show(Data("not a pdf".utf8)))
    #expect(controller.pageCount == 2, "the reading it had stays up")
  }

  @Test func aPdfIsSearched() {
    let controller = PDFViewerController()
    controller.pdfView.frame = NSRect(x: 0, y: 0, width: 400, height: 500)
    controller.show(ViewerFixtures.pdf(pages: 3))
    controller.find("NEEDLE")
    #expect(controller.matchCount == 3, "any case, once a page")
    #expect(controller.matchIndex == 1)
    controller.findNext()
    #expect(controller.matchIndex == 2)
    controller.findNext(back: true)
    controller.findNext(back: true)
    #expect(controller.matchIndex == 3, "round the end")
    controller.find("absent")
    #expect(controller.matchCount == 0)
    controller.find("")
    #expect(controller.pdfView.highlightedSelections == nil)
  }
}

/// The viewers' web view, for real (WebKit's processes need the host): the private
/// scheme serving the page and its files, JavaScript off, the network and the disk
/// out of reach, and the place kept across a reload.
@MainActor
@Suite(
  .serialized,
  .enabled(if: outsideTestsEnabled, "WebKit needs the host; run via swift-test-outside"))
struct OutsideViewerWebTests {
  /// What the page's loads were answered from, and what was asked.
  final class Files {
    var files: [String: (Data, String)] = [:]
    var asked: [ViewerWeb.Target] = []
  }

  let files = Files()
  let rules = FileManager.default.temporaryDirectory
    .appendingPathComponent("macs-viewer-rules-\(UUID().uuidString)")

  private func controller(document: String) -> ViewerWebController {
    try? FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    let files = self.files
    let controller = ViewerWebController(rulesDirectory: rules) { url in
      guard let target = ViewerWeb.target(of: url, document: document) else { return nil }
      files.asked.append(target)
      switch target {
      case .document: return files.files[""].map { (data: $0.0, mediaType: $0.1) }
      case .resource(let path): return files.files[path].map { (data: $0.0, mediaType: $0.1) }
      }
    }
    controller.webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    return controller
  }

  /// Shows a revision and waits for its load to finish (or thirty seconds, for a loaded machine).
  private func show(_ controller: ViewerWebController, _ document: String, revision: Int = 1) async
  {
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      var waiting = true
      controller.onLoaded = {
        guard waiting else { return }
        waiting = false
        done.resume()
      }
      controller.show(document: document, revision: revision)
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(30))
        guard waiting else { return }
        waiting = false
        Issue.record("the page didn't finish loading: \(controller.failure ?? "no failure")")
        done.resume()
      }
    }
    controller.onLoaded = {}
  }

  /// The app's own script, which content JavaScript being off doesn't stop.
  private func script(_ controller: ViewerWebController, _ source: String) async -> Any? {
    await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
      controller.webView.evaluateJavaScript(source) { result, _ in
        nonisolated(unsafe) let result = result
        done.resume(returning: result)
      }
    }
  }

  private func html(_ body: String, title: String = "Page") -> (Data, String) {
    (
      Data(
        "<!doctype html><html><head><title>\(title)</title></head><body>\(body)</body></html>".utf8),
      "text/html"
    )
  }

  @Test func thePrivateSchemeServesThePageAndTheFilesItLinksTo() async {
    let png = ViewerFixtures.image(width: 24, height: 12)
    files.files[""] = html(
      #"<link rel="stylesheet" href="style.css"><img src="img/a%20b.png"><img src="../logo.png"><img src="absent.png">"#
    )
    files.files["style.css"] = (Data("body { margin: 7px; }".utf8), "text/css")
    files.files["img/a b.png"] = (png, "image/png")
    files.files["../logo.png"] = (png, "image/png")
    let controller = controller(document: "docs/page.html")
    await show(controller, "docs/page.html")

    #expect(controller.failure == nil)
    #expect(files.asked.first == .document)
    #expect(
      Set(files.asked.dropFirst().map { "\($0)" }) == [
        "resource(\"style.css\")", "resource(\"img/a b.png\")", "resource(\"../logo.png\")",
        "resource(\"absent.png\")",
      ], "each as a path from the document's folder")
    #expect(await script(controller, "document.title") as? String == "Page")
    let widths =
      await script(controller, "Array.from(document.images).map(i => i.naturalWidth)") as? [Int]
    #expect(widths == [24, 24, 0], "the ones it was given drew; the one it wasn't didn't")
    #expect(
      await script(controller, "getComputedStyle(document.body).marginLeft") as? String == "7px",
      "the stylesheet applied")
  }

  @Test func javaScriptIsOff() async {
    files.files[""] = html(
      #"<script>document.title = 'Ran';</script><img src="x.png" onerror="document.title = 'Ran'"><p onclick="1">text</p>"#,
      title: "Before")
    files.files["inline.js"] = (Data("document.title = 'Ran';".utf8), "text/javascript")
    let controller = controller(document: "page.html")
    await show(controller, "page.html")
    try? await Task.sleep(for: .milliseconds(200))
    #expect(await script(controller, "document.title") as? String == "Before")
    #expect(!controller.webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)
  }

  @Test func theNetworkAndTheDiskAreOutOfReach() async throws {
    // A listener of this test's own: anything that reaches the network connects to it.
    final class Count: @unchecked Sendable {
      private let lock = NSLock()
      private var value = 0
      func add() { lock.withLock { value += 1 } }
      var total: Int { lock.withLock { value } }
    }
    let count = Count()
    let listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { connection in
      count.add()
      connection.cancel()
    }
    listener.start(queue: .global())
    defer { listener.cancel() }
    for _ in 0..<250 where listener.port == nil || listener.port?.rawValue == 0 {
      try await Task.sleep(for: .milliseconds(20))
    }
    let port = try #require(listener.port?.rawValue)

    // The listener does count a connection: the check below means something.
    let probe = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    probe.start(queue: .global())
    for _ in 0..<50 where count.total == 0 { try await Task.sleep(for: .milliseconds(20)) }
    probe.cancel()
    #expect(count.total == 1)

    // A real image on disk, which a `file:` load would draw.
    let png = ViewerFixtures.image(width: 24, height: 12)
    let onDisk = FileManager.default.temporaryDirectory
      .appendingPathComponent("macs-viewer-\(UUID().uuidString).png")
    try png.write(to: onDisk)
    defer { try? FileManager.default.removeItem(at: onDisk) }

    let web = "http://127.0.0.1:\(port)"
    files.files[""] = html(
      """
      <link rel="stylesheet" href="\(web)/style.css">
      <img src="own.png"><img src="\(web)/a.png"><img src="\(onDisk.absoluteString)">
      <iframe src="\(web)/frame.html"></iframe>
      <object data="\(web)/object.svg"></object>
      <video src="\(web)/video.mp4" autoplay></video>
      """)
    files.files["own.png"] = (png, "image/png")
    let controller = controller(document: "page.html")
    await show(controller, "page.html")
    try await Task.sleep(for: .milliseconds(500))

    #expect(count.total == 1, "nothing but the probe reached the network")
    let widths =
      await script(controller, "Array.from(document.images).map(i => i.naturalWidth)") as? [Int]
    #expect(widths == [24, 0, 0], "the private scheme's drew; the web's and the disk's didn't")
    #expect(files.asked.map { "\($0)" } == ["document", "resource(\"own.png\")"])

    // The control: with the rules taken away the same page does reach the listener,
    // so it is the rules that kept it out above.
    controller.webView.configuration.userContentController.removeAllContentRuleLists()
    await show(controller, "page.html", revision: 2)
    for _ in 0..<100 where count.total == 1 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(count.total > 1, "without the rules the page's loads go out")
  }

  @Test func aReloadKeepsThePlaceAndShowsTheNewPage() async {
    files.files[""] = html(#"<div style="height: 6000px">one</div>"#, title: "One")
    let controller = controller(document: "page.html")
    await show(controller, "page.html")
    _ = await script(controller, "window.scrollTo(0, 1500)")
    #expect(await script(controller, "window.scrollY") as? Int == 1500)

    files.files[""] = html(#"<div style="height: 6000px">two</div>"#, title: "Two")
    await show(controller, "page.html", revision: 2)
    #expect(await script(controller, "document.title") as? String == "Two", "the new reading")
    #expect(await script(controller, "window.scrollY") as? Int == 1500, "where it was")
    #expect(files.asked.filter { $0 == .document }.count == 2)

    // The same revision again loads nothing.
    controller.show(document: "page.html", revision: 2)
    try? await Task.sleep(for: .milliseconds(200))
    #expect(files.asked.filter { $0 == .document }.count == 2)
  }

  @Test func anSvgIsDrawnAsADocumentAndZoomsToFit() async {
    files.files[""] = (
      Data(
        #"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><rect width="200" height="100" fill="teal"/><image href="part.png" width="24" height="12"/></svg>"#
          .utf8),
      "image/svg+xml"
    )
    files.files["part.png"] = (ViewerFixtures.image(width: 24, height: 12), "image/png")
    let controller = controller(document: "art/diagram.svg")
    await show(controller, "art/diagram.svg")
    #expect(controller.failure == nil)
    #expect(await script(controller, "document.documentElement.localName") as? String == "svg")
    #expect(files.asked.contains(.resource("part.png")), "an SVG's linked file is asked for too")

    controller.zoomToFit()
    for _ in 0..<50 where controller.zoom == 1 { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(abs(controller.zoom - 4) < 0.01, "200 × 100 in 800 × 600")
    controller.setZoom(100)
    #expect(controller.zoom == ViewerWebController.zoomRange.upperBound)
    controller.setZoom(1)
    #expect(controller.webView.pageZoom == 1)
  }
}
