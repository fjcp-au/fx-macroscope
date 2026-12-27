import AppKit
import MacsModel
import UniformTypeIdentifiers

/// The list's real file icons (macs-3): NSWorkspace's, as Finder draws them, kept in a
/// `FileIconCache` so each kind of file loads once.
@MainActor
enum FileIcons {
  static let cache = FileIconCache<NSImage> { url in
    let image = NSWorkspace.shared.icon(forFile: url.path)
    image.size = NSSize(width: 16, height: 16)
    return image
  }

  /// `url`'s icon, at the list's row size.
  static func icon(for url: URL, isFolder: Bool) -> NSImage {
    cache.icon(for: url, isFolder: isFolder)
  }

  // MARK: Links (macs-22)

  /// The links' icons, each kept by what its base is: the original's kind, or the generic
  /// icon's.
  private static var linkIcons: [AnyHashable: NSImage] = [:]
  /// The Finder's own arrow; nil where the system has none, and a drawn one stands in.
  private static let aliasBadge = NSImage(
    contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/AliasBadgeIcon.icns")

  /// A link's icon, at the list's row size: its base with the Finder's arrow over it. The
  /// base is the original's icon for an original inside the macrospace, else the generic
  /// file's or folder's, so nothing outside the macrospace is read.
  static func icon(for link: LinkIcon) -> NSImage {
    let key: AnyHashable
    let base: () -> NSImage
    switch link {
    case .original(let url, let folder):
      key = FileIconCache<NSImage>.key(for: url, isFolder: folder)
      base = { cache.icon(for: url, isFolder: folder) }
    case .generic(let folder):
      key = folder
      base = { generic(folder: folder) }
    }
    if let icon = linkIcons[key] { return icon }
    let icon = badged(base())
    linkIcons[key] = icon
    return icon
  }

  /// The generic file's or folder's icon, read from no file.
  private static func generic(folder: Bool) -> NSImage {
    // A copy: the system's icon is shared, and its size is its users' own.
    let shared = NSWorkspace.shared.icon(for: folder ? .folder : .data)
    let image = (shared.copy() as? NSImage) ?? shared
    image.size = NSSize(width: 16, height: 16)
    return image
  }

  /// `base` with the arrow drawn over it.
  private static func badged(_ base: NSImage) -> NSImage {
    let badge = aliasBadge
    return NSImage(size: base.size, flipped: false) { rect in
      base.draw(in: rect)
      if let badge { badge.draw(in: rect) } else { drawArrow(in: rect) }
      return true
    }
  }

  /// The stand-in arrow: a white rounded square at the bottom left, with an arrow in it.
  nonisolated private static func drawArrow(in rect: NSRect) {
    let side = rect.width * 0.45
    let box = NSRect(x: rect.minX, y: rect.minY, width: side, height: side)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: box, xRadius: side * 0.2, yRadius: side * 0.2).fill()
    guard
      let arrow = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: "Link")?
        .withSymbolConfiguration(.init(pointSize: side * 0.8, weight: .bold))
    else { return }
    arrow.draw(in: box.insetBy(dx: side * 0.15, dy: side * 0.15))
  }
}

/// What a link's icon is drawn from (macs-22): the original's file, inside the macrospace,
/// or the generic icon.
enum LinkIcon: Hashable {
  case original(URL, folder: Bool)
  case generic(folder: Bool)
}
