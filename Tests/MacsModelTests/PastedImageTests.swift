import AppKit
import Foundation
import Testing

@testable import MacsModel

/// Serialized: run in parallel, the PNG tests hang inside ImageIO, in `PastedImage.prepare`
/// (29 Nov: eight PNG tests began and none returned or reached the save); one at a time
/// the suite passes in about 9 s. It hides no app bug: the app pastes on the main actor,
/// one image at a time.
@Suite(.serialized) struct PastedImageTests {
  // A 1×1 red PNG, the smallest image a paste realistically carries.
  private static let png = Data([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0xDA, 0x63, 0xFC, 0xCF, 0xC0, 0x50,
    0x0F, 0x00, 0x04, 0x85, 0x01, 0x80, 0x84, 0xA9, 0x8C, 0x21, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
    0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ])

  // MARK: Fixtures

  /// A real bitmap of the given pixel size: flat grey, or noise (which compresses
  /// badly, so it can push a paste over a byte budget).
  private static func bitmap(_ width: Int, _ height: Int, noise: Bool = false) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let bytes = rep.bitmapData!
    var seed: UInt32 = 0x1234_5678
    for i in 0..<(rep.bytesPerRow * height) {
      if noise {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        bytes[i] = i % 4 == 3 ? 0xFF : UInt8(truncatingIfNeeded: seed >> 24)
      } else {
        bytes[i] = i % 4 == 3 ? 0xFF : 0x80
      }
    }
    return rep
  }

  private static func pngBytes(of width: Int, _ height: Int, noise: Bool = false) -> Data {
    bitmap(width, height, noise: noise).representation(using: .png, properties: [:])!
  }

  private static func jpegBytes(of width: Int, _ height: Int) -> Data {
    bitmap(width, height).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
  }

  private static func pixelSize(_ data: Data) throws -> (width: Int, height: Int) {
    let rep = try #require(NSBitmapImageRep(data: data))
    return (rep.pixelsWide, rep.pixelsHigh)
  }

  private static func ready(_ preparation: PastedImage.Preparation) throws -> PastedImage.Prepared {
    guard case .ready(let prepared) = preparation else {
      Issue.record("expected ready, got \(preparation)")
      throw CancellationError()
    }
    return prepared
  }

  // MARK: Preparing a paste

  @Test func fittingPngIsKeptByteForByte() throws {
    let prepared = try Self.ready(PastedImage.prepare(Self.png))
    #expect(prepared == PastedImage.Prepared(data: Self.png, ext: "png", note: nil))
  }

  @Test func fittingJpegIsKeptByteForByte() throws {
    let jpeg = Self.jpegBytes(of: 800, 600)
    let prepared = try Self.ready(PastedImage.prepare(jpeg))
    #expect(prepared == PastedImage.Prepared(data: jpeg, ext: "jpg", note: nil))
  }

  @Test func tiffBecomesPngAtTheSameSize() throws {
    let tiff = try #require(Self.bitmap(300, 200).tiffRepresentation)
    let prepared = try Self.ready(PastedImage.prepare(tiff))
    #expect(prepared.ext == "png")
    #expect(prepared.note?.hasPrefix("TIFF → PNG, ") == true)
    #expect(try Self.pixelSize(prepared.data) == (300, 200))
  }

  @Test func oversizedPngIsCappedToMaxDimension() throws {
    let prepared = try Self.ready(PastedImage.prepare(Self.pngBytes(of: 5000, 2000)))
    #expect(prepared.ext == "png")
    let size = try Self.pixelSize(prepared.data)
    #expect(size.width == PastedImage.maxDimension)
    #expect((818...820).contains(size.height))  // the 5:2 aspect kept
    #expect(prepared.note?.hasPrefix("5000×2000 PNG → 2048×") == true)
  }

  @Test func portraitOversizeCapsItsLongSide() throws {
    let prepared = try Self.ready(PastedImage.prepare(Self.pngBytes(of: 1000, 4000)))
    #expect(try Self.pixelSize(prepared.data) == (512, 2048))
  }

  @Test func oversizedPhotoStaysJpeg() throws {
    let prepared = try Self.ready(PastedImage.prepare(Self.jpegBytes(of: 3000, 1500)))
    #expect(prepared.ext == "jpg")
    #expect(try Self.pixelSize(prepared.data) == (2048, 1024))
    #expect(prepared.note?.hasPrefix("3000×1500 JPEG → 2048×1024 JPEG, ") == true)
  }

  @Test func overBudgetPasteStepsDownUntilItFits() throws {
    let noisy = Self.pngBytes(of: 1024, 1024, noise: true)
    let budget = 500_000
    #expect(noisy.count > budget)
    let prepared = try Self.ready(PastedImage.prepare(noisy, budget: budget))
    #expect(prepared.data.count <= budget)
    let size = try Self.pixelSize(prepared.data)
    #expect(size.width < 1024 && size.width >= PastedImage.minDimension)
    #expect(size.width == size.height)
  }

  @Test func pasteThatNeverFitsIsRefused() {
    guard case .refused(let why) = PastedImage.prepare(Self.pngBytes(of: 600, 600, noise: true), budget: 1_000)
    else { Issue.record("expected a refusal"); return }
    #expect(why == "too large: still over 0.0 MB at 256 px")
  }

  @Test func nonImageIsRefused() {
    #expect(PastedImage.prepare(Data("<svg/>".utf8)) == .refused("not an image MACS can read"))
    #expect(PastedImage.prepare(Data()) == .refused("not an image MACS can read"))
  }

  // MARK: Reporting a paste

  @Test func singlePasteIsLabelledImage() {
    let report = PastedImage.report([.file(name: "a.jpg", note: "TIFF → PNG, 0.1 MB")])
    #expect(report.notes == "image: TIFF → PNG, 0.1 MB")
    #expect(report.warnings == nil)
  }

  @Test func severalPastesAreNumbered() {
    let report = PastedImage.report([
      .file(name: "a.png", note: nil),
      .refused("not an image MACS can read"),
      .file(name: "c.jpg", note: "4032×3024 HEIC → 2048×1536 JPEG, 0.6 MB"),
      .refused("too large"),
    ])
    #expect(report.notes == "image 3: 4032×3024 HEIC → 2048×1536 JPEG, 0.6 MB")
    #expect(report.warnings == "image 2 not attached: not an image MACS can read · image 4 not attached: too large")
  }

  @Test func untouchedPastesReportNothing() {
    let report = PastedImage.report([.file(name: "a.png", note: nil)])
    #expect(report.notes == nil && report.warnings == nil)
  }

  // MARK: Saving into the transfer dir

  @Test func saveWritesTheNamedFileIntoTmpPasted() throws {
    let root = try TemporaryDirectory()
    let saved = PastedImage.save(Self.png, index: 2, stamp: "20261021-174530", into: root.url)
    #expect(saved == .file(name: "paste-20261021-174530-2.png", note: nil))
    let written = try Data(contentsOf: root.url.appending(path: "tmp/pasted/paste-20261021-174530-2.png"))
    #expect(written == Self.png)
  }

  @Test func nonImageSavesNothing() throws {
    let root = try TemporaryDirectory()
    #expect(
      PastedImage.save(Data("nope".utf8), index: 1, stamp: "20261021-174530", into: root.url)
        == .refused("not an image MACS can read"))
    #expect(!FileManager.default.fileExists(atPath: root.url.appending(path: "tmp/pasted").path))
  }

  @Test func aLinkedTmpRefusesThePasteAndWritesNothingWhereItLeads() throws {
    let root = try TemporaryDirectory()
    let elsewhere = try TemporaryDirectory()
    try FileManager.default.createSymbolicLink(
      at: root.url.appending(path: "tmp"), withDestinationURL: elsewhere.url)
    let saved = PastedImage.save(Self.png, index: 1, stamp: "20261021-174530", into: root.url)
    guard case .refused = saved else {
      Issue.record("a paste through a linked tmp/ was saved: \(saved)")
      return
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.url.path).isEmpty)
  }

  @Test func aMicrospaceReachedThroughALinkStillTakesThePaste() throws {
    let real = try TemporaryDirectory()
    let holder = try TemporaryDirectory()
    let alias = holder.url.appending(path: "alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real.url)
    let saved = PastedImage.save(Self.png, index: 1, stamp: "20261021-174530", into: alias)
    #expect(saved == .file(name: "paste-20261021-174530-1.png", note: nil))
    let written = try Data(contentsOf: real.url.appending(path: "tmp/pasted/paste-20261021-174530-1.png"))
    #expect(written == Self.png)
  }

  // MARK: The note

  @Test func noteListsEveryPasteWithItsPath() {
    #expect(
      PastedImage.attachmentNote(["tmp/pasted/paste-1.png", "tmp/pasted/paste-2.png"])
        == " [attached: tmp/pasted/paste-1.png, tmp/pasted/paste-2.png]")
  }

  @Test func noPastesNoNote() {
    #expect(PastedImage.attachmentNote([]) == nil)
  }

  // MARK: File URLs (Finder copies)

  @Test func imageFileExtensionsCountAsImages() {
    #expect(PastedImage.isImageFile(URL(fileURLWithPath: "/x/a.PNG")))
    #expect(PastedImage.isImageFile(URL(fileURLWithPath: "/x/a.heic")))
    #expect(!PastedImage.isImageFile(URL(fileURLWithPath: "/x/noext")))
    #expect(!PastedImage.isImageFile(URL(fileURLWithPath: "/x/a.txt")))
  }
}

/// A unique scratch directory, removed on scope exit.
final class TemporaryDirectory {
  let url: URL

  init() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    self.url = url
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }
}
