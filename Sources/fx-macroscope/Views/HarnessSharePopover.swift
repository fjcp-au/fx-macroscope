import AppKit
import Observation

/// The sharing popover's content, in AppKit (macs-7), from the sidebar's sharing button,
/// for a window shared through its harness: the QR code for the iPhone app, the link to
/// paste, the Tailscale label, and Stop Sharing. A popover, never a sheet, so the window
/// stays usable while the phone is attached.
///
/// Every state is drawn at the size of the shared one (the human, 7 Nov): the popover opens
/// while sharing is still starting, and AppKit places it for that first size, so content
/// that grew when the QR code arrived ran off a sharing button low on the screen. The
/// other states sit over a see-through copy of the shared layout instead, which keeps its
/// place.
@MainActor
final class HarnessSharePopover: NSViewController {
  let model: AppModel
  let manager: WindowManager
  static let width: CGFloat = 340
  static let padding: CGFloat = 18
  /// The QR card's side: the code's 200 points and the card's padding.
  static let codeSide: CGFloat = 200 + 2 * QRCodeView.padding

  /// A link of the shared one's shape, for sizing the other states (never shown).
  static let placeholder = URL(string: "http://placeholder.local:50000/?t=placeholder")!

  private(set) var copied = false
  /// The link the pairing layout shows, the placeholder while not shared.
  private(set) var shownURL: URL?

  let code = QRCodeView(
    text: HarnessSharePopover.placeholder.absoluteString, side: HarnessSharePopover.codeSide)
  let link = NSTextField(labelWithString: "")
  private(set) lazy var copyButton = NSButton(title: "Copy", target: self, action: #selector(copyLink))
  let tailscale = NSSwitch()
  let tokenWarning = NSTextField(wrappingLabelWithString: "")
  /// The shared layout: drawn in every state, see-through unless shared.
  let pairing = NSStackView()
  /// Starting, failed or off: what's drawn where the QR code will be.
  let spinner = SheetParts.spinner()
  let notSharedText = NSTextField(wrappingLabelWithString: "")
  private(set) lazy var notSharedButton = NSButton(title: "Share", target: self, action: #selector(share))
  private(set) lazy var notShared = NSStackView(views: [spinner, notSharedText, notSharedButton])
  private(set) lazy var stopButton = NSButton(
    title: "Stop Sharing", target: self, action: #selector(stopSharing))

  init(model: AppModel, manager: WindowManager) {
    self.model = model
    self.manager = manager
    super.init(nibName: nil, bundle: nil)
    track()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Applies the model's state, and again whenever what it read changes.
  private func track() {
    withObservationTracking {
      refresh()
    } onChange: { [weak self] in
      Task { @MainActor in self?.track() }
    }
  }

  override func loadView() {
    let inner = Self.width - 2 * Self.padding
    let title = NSTextField(labelWithString: "Share with phone")
    title.font = .preferredFont(forTextStyle: .headline)
    let intro = Self.centred(
      "Scan this in the FXIsoscope iPhone app, or paste the link into its pairing screen. "
        + "This window's harness serves it.",
      font: .preferredFont(forTextStyle: .callout), color: .secondaryLabelColor, width: inner)
    let heading = NSStackView(views: [title, intro])
    heading.orientation = .vertical
    heading.spacing = 4

    link.font = .monospacedSystemFont(
      ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    link.lineBreakMode = .byTruncatingMiddle
    link.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    let linkRow = NSStackView(views: [link, copyButton])
    linkRow.orientation = .horizontal
    linkRow.alignment = .firstBaseline
    linkRow.spacing = 8

    tailscale.target = self
    tailscale.action = #selector(tailscaleSwitched)
    let tailscaleLabel = NSTextField(labelWithString: "On Tailscale")
    let tailscaleRow = NSStackView(views: [tailscaleLabel, tailscale])
    tailscaleRow.orientation = .horizontal
    tailscaleRow.alignment = .centerY
    tailscaleRow.spacing = 8
    tailscaleRow.toolTip =
      "Say so when the phone connects over Tailscale: the host above drops its .local "
      + "suffix so MagicDNS resolves it. An indication only."

    tokenWarning.font = .preferredFont(forTextStyle: .caption1)
    tokenWarning.textColor = .systemOrange
    tokenWarning.alignment = .center
    tokenWarning.preferredMaxLayoutWidth = inner
    let footer = Self.centred(
      "Anyone with this link can see and type into this window's agents — keep it for "
        + "your devices. Works on your local network, or anywhere over Tailscale.",
      font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabelColor, width: inner)

    pairing.orientation = .vertical
    for part in [code, linkRow, tailscaleRow, tokenWarning, footer] { pairing.addArrangedSubview(part) }
    pairing.alignment = .centerX
    pairing.spacing = 14
    linkRow.widthAnchor.constraint(lessThanOrEqualToConstant: inner).isActive = true

    notShared.orientation = .vertical
    notShared.alignment = .centerX
    notShared.spacing = 10
    notShared.translatesAutoresizingMaskIntoConstraints = false
    notSharedText.font = .preferredFont(forTextStyle: .callout)
    notSharedText.alignment = .center
    notSharedText.preferredMaxLayoutWidth = inner

    let stopRow = NSStackView()
    stopRow.orientation = .horizontal
    stopRow.addView(stopButton, in: .trailing)

    let column = NSStackView(views: [heading, pairing, stopRow])
    column.orientation = .vertical
    column.alignment = .centerX
    column.spacing = 14
    column.translatesAutoresizingMaskIntoConstraints = false
    stopRow.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

    let container = NSView()
    container.addSubview(column)
    container.addSubview(notShared)
    NSLayoutConstraint.activate([
      container.widthAnchor.constraint(equalToConstant: Self.width),
      column.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.padding),
      column.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -Self.padding),
      column.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.padding),
      column.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -Self.padding),
      notShared.centerXAnchor.constraint(equalTo: pairing.centerXAnchor),
      notShared.centerYAnchor.constraint(equalTo: pairing.centerYAnchor),
      notShared.widthAnchor.constraint(lessThanOrEqualTo: pairing.widthAnchor),
    ])
    view = container
    refresh()
  }

  /// A centred, wrapping label.
  private static func centred(_ text: String, font: NSFont, color: NSColor, width: CGFloat)
    -> NSTextField
  {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = font
    field.textColor = color
    field.alignment = .center
    field.isSelectable = false
    field.preferredMaxLayoutWidth = width
    return field
  }

  /// Stop Sharing applies while shared, on the way, or failed (a window that shares again
  /// as it starts keeps trying until it's stopped); off, its row keeps its place.
  var canStop: Bool { model.harnessSharing != .off }

  /// Brings the popover in step with the model and the manager; everything it reads is
  /// tracked.
  func refresh() {
    let sharing = model.harnessSharing
    let url = manager.harnessPairingURL(model)
    let shown = url ?? Self.placeholder
    if shown != shownURL {
      shownURL = shown
      copied = false
    }
    code.text = shown.absoluteString
    link.stringValue = shown.absoluteString
    link.toolTip = shown.absoluteString
    copyButton.title = copied ? "Copied" : "Copy"
    tailscale.state = manager.isTailscaleOn ? .on : .off
    tokenWarning.stringValue = manager.tokenWarning ?? ""
    tokenWarning.isHidden = manager.tokenWarning == nil
    // Not shared: the pairing layout keeps its place, see-through, untouchable and out of
    // VoiceOver's way; what's drawn over it says why.
    let isShared = url != nil
    pairing.alphaValue = isShared ? 1 : 0
    for view in pairing.arrangedSubviews { Self.setReachable(view, isShared) }
    notShared.isHidden = isShared
    switch sharing {
    case .on, .starting:
      SheetParts.spin(spinner, !isShared)
      notSharedText.stringValue = "Starting to share…"
      notSharedText.textColor = .secondaryLabelColor
      notSharedButton.isHidden = true
    case .failed(let message):
      SheetParts.spin(spinner, false)
      notSharedText.stringValue = message
      notSharedText.textColor = .systemRed
      notSharedButton.title = "Try Again"
      notSharedButton.isHidden = false
    case .off:
      SheetParts.spin(spinner, false)
      notSharedText.stringValue = ""
      notSharedButton.title = "Share"
      notSharedButton.isHidden = false
    }
    notSharedText.isHidden = notSharedText.stringValue.isEmpty
    stopButton.alphaValue = canStop ? 1 : 0
    stopButton.isEnabled = canStop
  }

  /// Whether `view`'s controls take clicks and VoiceOver's notice.
  private static func setReachable(_ view: NSView, _ reachable: Bool) {
    if let control = view as? NSControl { control.isEnabled = reachable }
    view.setAccessibilityElement(reachable && !(view is NSStackView))
    for subview in (view as? NSStackView)?.arrangedSubviews ?? [] { setReachable(subview, reachable) }
  }

  // MARK: Actions

  @objc private func copyLink() {
    guard let shownURL, shownURL != Self.placeholder else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(shownURL.absoluteString, forType: .string)
    copied = true
    copyButton.title = "Copied"
  }

  @objc private func tailscaleSwitched() {
    manager.setTailscaleIndicator(tailscale.state == .on)
  }

  @objc private func share() { manager.shareThroughHarness(model) }

  @objc private func stopSharing() { model.unshareThroughHarness() }
}
