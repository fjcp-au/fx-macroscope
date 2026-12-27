import AppKit
import CoreImage

/// A QR code for a URL, rendered by Core Image's built-in generator, in AppKit (macs-7):
/// the share popover's pairing code, drawn crisp (no smoothing) on a rounded card with a
/// hairline border. No third-party dependency.
@MainActor
final class QRCodeView: NSView {
  /// The card's padding round the code, and its corners.
  static let padding: CGFloat = 8
  static let cornerRadius: CGFloat = 14

  var text: String {
    didSet {
      guard text != oldValue else { return }
      image = Self.image(for: text, scale: scale)
      setAccessibilityLabel("QR code for \(text)")
      needsDisplay = true
    }
  }
  /// Rendered module (dot) size in pixels; the code scales to fit.
  let scale: CGFloat
  private(set) var image: CGImage?

  /// A card of `side` points square.
  init(text: String, scale: CGFloat = 6, side: CGFloat) {
    self.text = text
    self.scale = scale
    image = Self.image(for: text, scale: scale)
    super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: side),
      heightAnchor.constraint(equalToConstant: side),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel("QR code for \(text)")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func draw(_ dirtyRect: NSRect) {
    let card = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    NSColor.controlBackgroundColor.setFill()
    card.fill()
    NSColor.separatorColor.setStroke()
    card.lineWidth = 1
    card.stroke()
    let inner = bounds.insetBy(dx: Self.padding, dy: Self.padding)
    guard let image else {
      // The generator only fails for absurd inputs; the URL text below the code is always
      // there to type by hand.
      let symbol = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)
      symbol?.draw(in: inner.insetBy(dx: inner.width / 4, dy: inner.height / 4))
      return
    }
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    context.interpolationQuality = .none
    context.draw(image, in: inner)
    context.restoreGState()
  }

  /// The QR as a crisp CGImage with a quiet zone.
  static func image(for text: String, scale: CGFloat) -> CGImage? {
    let filter = CIFilter(name: "CIQRCodeGenerator")
    filter?.setValue(Data(text.utf8), forKey: "inputMessage")
    filter?.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter?.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let context = CIContext()
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return cgImage
  }
}
