import AppKit
import MacsModel

/// The pasteboard read for `PastedImage`: the one AppKit part, kept with the views that
/// paste; the saving (making a paste readable, naming it) lives in Model.
extension PastedImage {
  /// Reads every image on the pasteboard, best flavour per item, in paste order.
  /// A file URL to an image counts too (Finder copies): its bytes are read as-is.
  static func readImages(from pasteboard: NSPasteboard) -> [Data] {
    let items = pasteboard.pasteboardItems ?? []
    var images: [Data] = []
    for item in items {
      if let data = item.data(forType: .png) {
        images.append(data)
      } else if let data = item.data(forType: .tiff) {
        images.append(data)
      } else if let bytes = item.data(forType: .fileURL),
        let url = URL(dataRepresentation: bytes, relativeTo: nil), isImageFile(url),
        let data = try? Data(contentsOf: url)
      {
        images.append(data)
      }
    }
    return images
  }
}
