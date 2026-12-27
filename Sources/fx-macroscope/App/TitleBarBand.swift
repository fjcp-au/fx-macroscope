import AppKit

/// The title bar's band (item 160821): one colour across the window's whole width, over
/// Favourites, the list and the content panel alike, with the standard line along its
/// bottom, as the title bar was before the macOS 27 SDK (Finder's look, macs-2).
///
/// - **Why:** linked against SDK 27 (macs-9), AppKit draws no title bar background of its own:
///   what showed over the list was the list's scroll edge effect, and over the content panel
///   nothing, so the title bar seemed to stop at the list's edge, with no line under it.
/// - **Where:** a view of the split view's, as the banners are (`DetailBanners`): from the
///   split view's left edge to its right, at every width of Favourites, hidden or shown,
///   and from its top to the title bar's bottom (the safe area's top). The toolbar's items
///   sit above it.
/// - **Neutral:** the window's background colour; the window colour stays in Favourites,
///   below the band (item 20261201002827).
/// - **Clicks** pass through it, to the columns' title bar drag (`TitleBarDragController`).
/// - Every divider is cut under it, Favourites' too (`DividerCut`).
@MainActor
final class TitleBarBand: NSView {
  /// The line along the band's bottom: AppKit's own separator.
  let line = NSBox()

  override init(frame: NSRect) {
    super.init(frame: frame)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    setAccessibilityElement(false)
    line.boxType = .separator
    line.translatesAutoresizingMaskIntoConstraints = false
    addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: leadingAnchor),
      line.trailingAnchor.constraint(equalTo: trailingAnchor),
      line.bottomAnchor.constraint(equalTo: bottomAnchor),
      line.heightAnchor.constraint(equalToConstant: 1),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var wantsUpdateLayer: Bool { true }

  /// The colour, in the band's own appearance (light or dark).
  override func updateLayer() {
    layer?.backgroundColor = Self.background.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  /// Never the click's: it goes to the column under the band.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// The title bar's colour before the macOS 27 SDK: the window's background.
  static let background = NSColor.windowBackgroundColor
}
