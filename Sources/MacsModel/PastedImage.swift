import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images pasted into a composer: read off the pasteboard, saved into the
/// microspace's `tmp/pasted/`, and named in a note for the model to `read-binary`
/// — that tool copies the file into MICA's transfer dir and the harness promotes
/// the copy into the conversation's attachments store, which is what puts the
/// image on the wire. The paste itself never sits in `transfer/`: it is staging
/// for tool-run copies only, and the start-up sweep would destroy an unread paste
/// across a restart. `tmp/pasted/` is gitignored scratch that survives. (A native
/// paste channel in the protocol is the real fix someday; the note is the honest
/// v1.) Pure helpers are unit-testable; the pasteboard read is `Views/PastedImage+Pasteboard.swift`.
package enum PastedImage {
  /// Whether a file URL names an image the transcript could reasonably show.
  package static func isImageFile(_ url: URL) -> Bool {
    ["png", "tiff", "jpg", "jpeg", "gif", "heic", "webp"].contains(
      url.pathExtension.lowercased())
  }

  /// What became of one pasted image: a file in `tmp/pasted/` (with a note when MACS
  /// changed it on the way), or the reason it wasn't attached.
  package enum Saved: Equatable {
    case file(name: String, note: String?)
    case refused(String)
  }

  /// Saves image data into the microspace's `tmp/pasted/` as
  /// `paste-<stamp>-<n>.<ext>` — scratch the toolbox's `$/` read rule lets MICA
  /// open — after `prepare` has made it something the model can read. Creates the
  /// folder as needed; a refused paste writes nothing. The folders and the file are
  /// opened through `NoFollow` from the microspace (061732): a link at `tmp/` or
  /// `tmp/pasted/`, which an agent could plant, refuses the paste instead of writing
  /// where it leads.
  package static func save(_ data: Data, index: Int, stamp: String, into microspace: URL) -> Saved {
    let prepared: Prepared
    switch prepare(data) {
    case .refused(let why): return .refused(why)
    case .ready(let ready): prepared = ready
    }
    let name = "paste-\(stamp)-\(index).\(prepared.ext)"
    do {
      let folder = try NoFollow.openDirectory(
        pastedFolder(in: microspace), root: microspace, create: true)
      try NoFollow.replaceFile(named: name, in: folder, contents: prepared.data)
      return .file(name: name, note: prepared.note)
    } catch {
      return .refused("couldn't be saved: \(error.localizedDescription)")
    }
  }

  // MARK: Making a paste readable (backlog 20261030231347, 4 Nov)

  /// The providers' per-image dimension cap (px on the long side): Bedrock rejects
  /// anything over 3000 outright, and an oversized paste that reaches the wire
  /// poisons the whole conversation (every retry hits the same 400). 2048 keeps the
  /// detail the models actually use.
  package static let maxDimension = 2048

  /// The most bytes a saved paste may have: MICA's `read-binary` refuses files over
  /// 3.75 MiB (3,932,160 bytes, the 5 MiB base64 limit), so a bigger paste reaches
  /// the model as nothing. Kept a little under, for headroom.
  package static let byteBudget = 3_500_000

  /// The JPEG qualities tried in turn before the size steps down. Conservative (the human
  /// to check a live photo paste): 0.85 is visually clean for photos; the lower steps
  /// only come in for an image too busy to fit the budget at 0.85.
  package static let jpegQualities: [CGFloat] = [0.85, 0.75, 0.65]

  /// The smallest long side the step-down goes to before refusing the paste.
  package static let minDimension = 256

  /// A paste made ready to save: the bytes, their extension, and what MACS did to
  /// them (nil when it saved them as they came).
  package struct Prepared: Equatable {
    package init(data: Data, ext: String, note: String? = nil) {
      self.data = data
      self.ext = ext
      self.note = note
    }

    package var data: Data
    package var ext: String
    package var note: String?
  }

  package enum Preparation: Equatable {
    case ready(Prepared)
    case refused(String)
  }

  /// Makes pasted bytes something the model can read: any format ImageIO decodes
  /// (PNG, TIFF, JPEG, HEIC, GIF, WebP, …). A PNG or JPEG that already fits the
  /// dimension cap and the byte budget, the right way up, is kept byte for byte.
  /// Anything else is re-encoded — photos (JPEG, HEIC) as JPEG, the rest (screenshots,
  /// TIFF, GIF's first frame) as PNG — at most `maxDimension` on the long side, with
  /// the EXIF orientation applied; while it's over `budget`, JPEG steps through
  /// `jpegQualities`, then the size steps down by a quarter, to `minDimension`.
  package static func prepare(_ data: Data, budget: Int = byteBudget) -> Preparation {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      let typeID = CGImageSourceGetType(source) as String?,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
    else { return .refused("not an image MACS can read") }
    let type = UTType(typeID)
    let isPhoto = [UTType.jpeg, .heic, .heif].contains { type?.conforms(to: $0) == true }
    let output: UTType = isPhoto ? .jpeg : .png
    let ext = isPhoto ? "jpg" : "png"
    let longSide = max(width, height)
    let upright = (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1
    if type == output, longSide <= maxDimension, data.count <= budget, upright {
      return .ready(Prepared(data: data, ext: ext, note: nil))
    }
    let from = (width: width, height: height, kind: kindName(type))
    var side = min(longSide, maxDimension)
    while side >= minDimension {
      for quality in isPhoto ? jpegQualities.map(Optional.some) : [nil] {
        guard let encoded = encode(source, longSide: side, as: output, quality: quality) else {
          return .refused("couldn't be re-encoded")
        }
        if encoded.data.count <= budget {
          let note = changeNote(
            from: from, to: (encoded.width, encoded.height, kindName(output)),
            bytes: encoded.data.count)
          return .ready(Prepared(data: encoded.data, ext: ext, note: note))
        }
      }
      side = side * 3 / 4
    }
    return .refused("too large: still over \(megabytes(budget)) at \(minDimension) px")
  }

  /// The image redrawn at `longSide` px on its long side (never upscaled), the
  /// orientation applied, encoded as `type`.
  private static func encode(
    _ source: CGImageSource, longSide: Int, as type: UTType, quality: CGFloat?
  ) -> (data: Data, width: Int, height: Int)? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: longSide,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        output as CFMutableData, type.identifier as CFString, 1, nil)
    else { return nil }
    let properties: [CFString: Any] =
      quality.map { [kCGImageDestinationLossyCompressionQuality: $0] } ?? [:]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return (output as Data, image.width, image.height)
  }

  /// The composer's word on a changed paste: `4032×3024 HEIC → 2048×1536 JPEG, 0.6 MB`,
  /// or `TIFF → PNG, 1.2 MB` when only the format changed.
  package static func changeNote(
    from: (width: Int, height: Int, kind: String), to: (width: Int, height: Int, kind: String),
    bytes: Int
  ) -> String {
    let resized = (from.width, from.height) != (to.width, to.height)
    let change =
      resized
      ? "\(from.width)×\(from.height) \(from.kind) → \(to.width)×\(to.height) \(to.kind)"
      : from.kind == to.kind ? "\(to.kind) re-encoded" : "\(from.kind) → \(to.kind)"
    return "\(change), \(megabytes(bytes))"
  }

  /// An image type as the note names it: `JPEG`, `PNG`, `HEIC`, `TIFF`, …
  private static func kindName(_ type: UTType?) -> String {
    if type?.conforms(to: .jpeg) == true { return "JPEG" }
    return type?.preferredFilenameExtension?.uppercased() ?? "image"
  }

  private static func megabytes(_ bytes: Int) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_000_000)
  }

  /// The composer's lines for a paste: the notes on what MACS changed, and warnings
  /// for what it couldn't attach (`image 2 not attached: …`). Either nil when empty.
  package static func report(_ results: [Saved]) -> (notes: String?, warnings: String?) {
    var notes: [String] = []
    var warnings: [String] = []
    for (offset, result) in results.enumerated() {
      let label = results.count == 1 ? "image" : "image \(offset + 1)"
      switch result {
      case .file(_, let note?): notes.append("\(label): \(note)")
      case .file: break
      case .refused(let why): warnings.append("\(label) not attached: \(why)")
      }
    }
    return (
      notes.isEmpty ? nil : notes.joined(separator: " · "),
      warnings.isEmpty ? nil : warnings.joined(separator: " · ")
    )
  }

  /// The paste drop-box inside a microspace: `$tmp/pasted/`.
  package static func pastedFolder(in microspace: URL) -> URL {
    microspace.appending(path: "tmp/pasted")
  }

  /// The line suffix that tells the model what awaits it, e.g.
  /// ` [attached: tmp/pasted/paste-20261021-174530-1.png]` — the microspace-relative
  /// paths, comma-separated; each resolves against the microspace root and the model
  /// opens them with `read-binary`, which promotes it onto the wire as an image.
  package static func attachmentNote(_ names: [String]) -> String? {
    guard !names.isEmpty else { return nil }
    return " [attached: " + names.joined(separator: ", ") + "]"
  }

  /// A paste's timestamp: `20261021-174530` — sortable, collision-safe within a second.
  package static func stamp(_ date: Date = Date()) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    return String(
      format: "%04d%02d%02d-%02d%02d%02d",
      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0,
      parts.second ?? 0)
  }

}
