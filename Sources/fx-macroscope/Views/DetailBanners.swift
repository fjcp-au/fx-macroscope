import AppKit
import MacroHarness
import MacsSharedCore
import MacsSharedSwiftUI
import Observation
import SwiftUI

/// The window's strips, in AppKit (macs-7): the turns wait's and the update's, each shown
/// only while it has something to say. `MainSplitViewController` lays them under the title
/// bar from column 1's edge to the window's, as the toolbar is, never over Favourites
/// (item 044500), and starts the list and the detail below them; the split view's dividers
/// stop at their bottom edge (`DividerCut`, item 092924).
@MainActor
final class DetailBanners: NSStackView {
  let model: AppModel
  let manager: WindowManager
  let turnsWait = TurnsWaitBanner()
  let updated = UpdatedBanner()
  /// The Red Alert's, first so it sits above the rest (item 093439).
  let redAlert = RedAlertStrip()
  /// What says the app has been updated: the app's own watch, or a test's.
  let updateWatch: AppUpdateWatch
  /// Called when a banner shows or hides, so the window can move the columns under them
  /// (`MainSplitViewController.placeBanners`): a banner's change alone lays out only the
  /// banners, not the split view, so the columns stayed under it (item 20261205004816).
  var onShownChange: (@MainActor () -> Void)?

  init(model: AppModel, manager: WindowManager, updateWatch: AppUpdateWatch = .shared) {
    self.model = model
    self.manager = manager
    self.updateWatch = updateWatch
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .leading
    spacing = 0
    translatesAutoresizingMaskIntoConstraints = false
    for banner in [redAlert, turnsWait, updated] as [BannerStrip] {
      addArrangedSubview(banner)
      banner.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
    track()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Applies the state, and again whenever what it read changes.
  private func track() {
    withObservationTracking {
      refresh()
    } onChange: { [weak self] in
      Task { @MainActor in self?.track() }
    }
  }

  /// Shows each banner that has something to say, and hides the rest.
  func refresh() {
    let shown = arrangedSubviews.map(\.isHidden)
    defer { if arrangedSubviews.map(\.isHidden) != shown { onShownChange?() } }
    if let banner = model.redAlertBanner {
      redAlert.show(
        banner, letAllGo: { [model] in model.pressRedAlert(.letAllGo) },
        end: { [model] in model.pressRedAlert(.off) })
    } else {
      redAlert.isHidden = true
    }
    // A quit's wait shows in every window; a close's only in its macrospace's (040533).
    if let wait = manager.turnsWait(for: model) {
      turnsWait.show(
        message: wait.message(), nowTitle: wait.nowTitle, now: { wait.endNow() },
        cancel: { wait.cancel() })
    } else {
      turnsWait.isHidden = true
    }
    updated.isHidden = !updateWatch.isUpdated
  }

  /// The banners' height as laid out: none while all are hidden.
  var shownHeight: CGFloat {
    arrangedSubviews.contains { !$0.isHidden } ? frame.height : 0
  }
}

/// The detail item: the hosted detail. Given a model and its window, the root takes drops
/// of rows, column headers and Finder files (`ColumnDropView`, macs-27). The banners were
/// over its top edge until item 044500; they are the split view controller's now.
@MainActor
final class DetailContainerController: NSViewController {
  let content: NSViewController
  private weak var model: AppModel?
  private weak var macroWindow: MacroWindow?

  init(content: NSViewController, model: AppModel? = nil, window: MacroWindow? = nil) {
    self.content = content
    self.model = model
    self.macroWindow = window
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func loadView() {
    let frame = NSRect(x: 0, y: 0, width: 700, height: 640)
    let root: NSView =
      if let model, let macroWindow {
        ColumnDropView(frame: frame, model: model, window: macroWindow)
      } else {
        NSView(frame: frame)
      }
    addChild(content)
    let hosted = content.view
    hosted.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(hosted)
    NSLayoutConstraint.activate([
      hosted.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      hosted.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      hosted.topAnchor.constraint(equalTo: root.topAnchor),
      hosted.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    view = root
  }
}

/// A banner's strip: the bar's material, a row inset 12 by 6, and a hairline at the bottom.
@MainActor
class BannerStrip: NSVisualEffectView {
  let row = NSStackView()

  init() {
    super.init(frame: .zero)
    material = .headerView
    blendingMode = .withinWindow
    translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    let divider = NSBox()
    divider.boxType = .separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    addSubview(divider)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
      divider.leadingAnchor.constraint(equalTo: leadingAnchor),
      divider.trailingAnchor.constraint(equalTo: trailingAnchor),
      divider.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// A symbol in `color`, at the callout's size.
  static func symbol(_ name: String, color: NSColor) -> NSImageView {
    let image = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
    image.symbolConfiguration = .init(textStyle: .callout)
    image.contentTintColor = color
    image.setContentHuggingPriority(.required, for: .horizontal)
    return image
  }
}

/// A label that wraps to its width and keeps to `lines` lines, the last cut with an
/// ellipsis, so no text, however long, can grow its banner (v1.195.1, `TextLimitsTests`).
@MainActor
final class BannerLabel: NSTextField {
  init(lines: Int, font: NSFont, color: NSColor) {
    super.init(frame: .zero)
    isEditable = false
    isSelectable = false
    isBordered = false
    drawsBackground = false
    self.font = font
    textColor = color
    maximumNumberOfLines = lines
    lineBreakMode = .byWordWrapping
    cell?.wraps = true
    cell?.truncatesLastVisibleLine = true
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    setContentHuggingPriority(.defaultLow, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Wraps at the width it was given: its height follows the width, not the whole text.
  override func layout() {
    super.layout()
    if preferredMaxLayoutWidth != bounds.width {
      preferredMaxLayoutWidth = bounds.width
      invalidateIntrinsicContentSize()
    }
  }
}

/// A quiet strip once the app on disk has been replaced (an install over the running app):
/// the running copy can no longer open the system's folder pickers, so it says so, with the
/// way out (quit and reopen; the app doesn't relaunch itself, since 27 Nov).
@MainActor
final class UpdatedBanner: BannerStrip {
  static let words = "Updated. Quit and reopen FXMacroscope to use the new version and open folders."

  override init() {
    super.init()
    let text = BannerLabel(
      lines: 2, font: .preferredFont(forTextStyle: .callout), color: .secondaryLabelColor)
    text.stringValue = Self.words
    row.addView(Self.symbol("arrow.triangle.2.circlepath", color: .secondaryLabelColor), in: .leading)
    row.addView(text, in: .leading)
    isHidden = true
  }
}

/// The Red Alert's strip: scki's one banner (`RedAlertBannerView`), the same in macs and isos,
/// full width above the panes while an alert is on (item 093439).
@MainActor
final class RedAlertStrip: BannerStrip {
  private let host = NSHostingView(
    rootView: AnyView(EmptyView()))

  override init() {
    super.init()
    // The red banner takes the strip's own edges, not the row's inset, so it is full width;
    // the row stays empty and hidden, and the hairline stays on top.
    row.isHidden = true
    host.translatesAutoresizingMaskIntoConstraints = false
    addSubview(host, positioned: .below, relativeTo: row)
    NSLayoutConstraint.activate([
      host.leadingAnchor.constraint(equalTo: leadingAnchor),
      host.trailingAnchor.constraint(equalTo: trailingAnchor),
      host.topAnchor.constraint(equalTo: topAnchor),
      host.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    isHidden = true
  }

  /// The buttons' closures as last shown: a test calls them to see what each one asks for.
  private(set) var letAllGo: (() -> Void)?
  private(set) var end: (() -> Void)?

  /// Shows `banner`, its buttons calling `letAllGo` and `end`.
  func show(
    _ banner: RedAlertBanner, letAllGo: @escaping () -> Void, end: @escaping () -> Void
  ) {
    self.letAllGo = letAllGo
    self.end = end
    host.rootView = AnyView(
      RedAlertBannerView(banner: banner, letAllGo: letAllGo, end: end))
    isHidden = false
  }
}

/// The banner while a quit, or a macrospace's close, waits for turns to end: who it waits
/// for, Quit Now (or Close Now) and Cancel.
@MainActor
final class TurnsWaitBanner: BannerStrip {
  static let messageLines = 2
  static let messageFont = NSFont.preferredFont(forTextStyle: .callout)

  let spinner = SheetParts.spinner()
  let message = BannerLabel(lines: messageLines, font: messageFont, color: .secondaryLabelColor)
  private(set) lazy var nowButton = NSButton(
    title: EndQuestion.quitNowTitle, target: self, action: #selector(nowClicked))
  private(set) lazy var cancelButton = NSButton(
    title: EndQuestion.cancelTitle, target: self, action: #selector(cancelClicked))
  private var onNow: () -> Void = {}
  private var onCancel: () -> Void = {}

  override init() {
    super.init()
    row.addView(spinner, in: .leading)
    row.addView(message, in: .leading)
    row.addView(nowButton, in: .trailing)
    row.addView(cancelButton, in: .trailing)
    isHidden = true
  }

  /// Shows the banner with `message`, its buttons `nowTitle`, calling `now`, and Cancel,
  /// calling `cancel`.
  func show(
    message text: String, nowTitle: String = EndQuestion.quitNowTitle,
    now: @escaping () -> Void, cancel: @escaping () -> Void
  ) {
    message.stringValue = text
    message.toolTip = text
    nowButton.title = nowTitle
    onNow = now
    onCancel = cancel
    SheetParts.spin(spinner, true)
    isHidden = false
  }

  @objc private func nowClicked() { onNow() }
  @objc private func cancelClicked() { onCancel() }
}
