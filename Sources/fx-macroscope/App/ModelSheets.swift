import AppKit
import Observation

/// A window's sheets in AppKit (macs-7, AppKit 7, item 113361): what ContentView's
/// `.sheet(item:)` modifiers did before. It watches the model and puts up the sheet it
/// asks for (`wanted`), one at a time; a sheet closes when the model lets go of its state
/// (Cancel, or the work done), or gives way to another the model asks for instead.
@MainActor
final class ModelSheets {
  /// Which sheet, and for what: a new id is a new sheet.
  enum Kind: Equatable {
    case makeMicrospace(String)
  }

  let model: AppModel
  let manager: WindowManager
  /// The window's part (macs-19): a sheet comes up only in the window that asked for it.
  let macroWindow: MacroWindow
  weak var window: NSWindow?
  /// The sheet that is up, and what it shows.
  private(set) var shown: (kind: Kind, content: ModelSheet, sheet: NSWindow)?

  init(model: AppModel, manager: WindowManager, window: MacroWindow? = nil) {
    self.model = model
    self.manager = manager
    macroWindow = window ?? model.macroWindow
  }

  /// Starts putting up `window`'s sheets as the model asks for them.
  func install(in window: NSWindow) {
    self.window = window
    track()
  }

  /// Applies the model's state, and again whenever what it read changes.
  func track() {
    withObservationTracking {
      apply()
    } onChange: { [weak self] in
      Task { @MainActor in self?.track() }
    }
  }

  /// The sheet the model asks for, if any; when it holds several, the first of these.
  /// None in a window other than the one that asked (`AppModel.showsSheets(in:)`).
  var wanted: Kind? {
    guard model.showsSheets(in: macroWindow) else { return nil }
    return model.microspaceMaking.map { .makeMicrospace($0.id) }
  }

  /// The sheet's content for `kind`, built but not shown; for the presenter and the tests.
  func content(for kind: Kind) -> ModelSheet? {
    let content = madeContent(for: kind)
    content?.macroWindow = macroWindow
    return content
  }

  private func madeContent(for kind: Kind) -> ModelSheet? {
    switch kind {
    case .makeMicrospace:
      return model.microspaceMaking.map { MakeMicrospaceSheet(model: model, making: $0) }
    }
  }

  /// Brings the sheet that is up in step with the model, or swaps it for the one wanted.
  /// Everything read here is tracked, the sheet's own reads included.
  private func apply() {
    model.within(macroWindow) { applyHere() }
  }

  private func applyHere() {
    let kind = wanted
    if let shown, shown.kind == kind {
      shown.content.refresh()
      return
    }
    close()
    guard let kind, let window, let content = content(for: kind) else { return }
    content.refresh()
    let sheet = NSWindow(contentViewController: content)
    sheet.styleMask = [.titled]
    shown = (kind, content, sheet)
    window.beginSheet(sheet)
  }

  /// Takes the sheet that is up down.
  private func close() {
    guard let shown else { return }
    self.shown = nil
    if let parent = shown.sheet.sheetParent {
      parent.endSheet(shown.sheet)
    } else {
      shown.sheet.orderOut(nil)
    }
  }
}

/// A sheet's AppKit content: its controls are made with it, `refresh` brings them in
/// step with the model (`ModelSheets` calls it on every change while the sheet is up),
/// and its buttons act on the model, which closes the sheet by letting go of its state.
@MainActor
class ModelSheet: NSViewController {
  /// The window the sheet is up in (macs-19): its buttons act within it.
  var macroWindow: MacroWindow?

  init() {
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The sheet's views, top to bottom; `loadView` stacks them at `width`.
  func rows() -> [NSView] { [] }

  /// The sheet's width.
  var width: CGFloat { 440 }

  /// Brings the controls in step with the model; a sheet overrides it.
  func refresh() {}

  override func loadView() {
    view = SheetParts.column(rows(), width: width)
  }
}

/// The pieces every sheet is made of, as SwiftUI's sheets had them: a headline, notes in
/// the secondary colour, labelled fields, a refusal in red, and the buttons with a
/// spinner while the harness works.
@MainActor
enum SheetParts {
  /// The sheets' padding and the space between their rows.
  static let padding: CGFloat = 20
  static let spacing: CGFloat = 12
  /// Escape, Cancel's key.
  static let escape = "\u{1b}"

  static func heading(_ text: String = "") -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    field.lineBreakMode = .byTruncatingMiddle
    return field
  }

  /// A wrapping note, secondary; `small` for the caption-sized ones.
  static func note(_ text: String, small: Bool = false) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.textColor = .secondaryLabelColor
    field.isSelectable = false
    if small { field.font = .systemFont(ofSize: NSFont.smallSystemFontSize) }
    return field
  }

  /// The harness's refusal, red and selectable; hidden while there is none.
  static func refusal() -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: "")
    field.textColor = .systemRed
    field.isSelectable = true
    field.isHidden = true
    return field
  }

  /// Shows `text` in `field`, or hides it when there is none.
  static func show(_ text: String?, in field: NSTextField) {
    field.stringValue = text ?? ""
    field.isHidden = text == nil
  }

  static func field(placeholder: String) -> NSTextField {
    let field = NSTextField(string: "")
    field.placeholderString = placeholder
    field.bezelStyle = .roundedBezel
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return field
  }

  /// A label and its controls on one line, the first control taking the room left.
  static func row(_ label: String, _ controls: NSView...) -> NSStackView {
    let title = NSTextField(labelWithString: label)
    title.setContentHuggingPriority(.required, for: .horizontal)
    title.setContentCompressionResistancePriority(.required, for: .horizontal)
    let row = NSStackView(views: [title] + controls)
    row.orientation = .horizontal
    row.alignment = .firstBaseline
    row.spacing = 8
    return row
  }

  static func button(_ title: String, key: String, target: AnyObject, action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.keyEquivalent = key
    return button
  }

  /// The small spinner beside the buttons while the harness works.
  static func spinner() -> NSProgressIndicator {
    let spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    spinner.setAccessibilityLabel("In progress")
    return spinner
  }

  /// Starts or stops the spinner; a stopped one is hidden too, so it takes no room and the
  /// tests can see it.
  static func spin(_ spinner: NSProgressIndicator, _ on: Bool) {
    spinner.isHidden = !on
    if on { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
  }

  /// The buttons' line: the spinner at the leading end, the buttons at the trailing end,
  /// the default one last.
  static func buttons(spinner: NSView?, _ buttons: NSButton...) -> NSStackView {
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 8
    if let spinner { row.addView(spinner, in: .leading) }
    for button in buttons { row.addView(button, in: .trailing) }
    return row
  }

  /// A warning: the triangle and the text, orange.
  static func warning() -> (row: NSStackView, text: NSTextField) {
    let image = NSImageView(
      image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        ?? NSImage())
    image.contentTintColor = .systemOrange
    image.setContentHuggingPriority(.required, for: .horizontal)
    let text = NSTextField(wrappingLabelWithString: "")
    text.textColor = .systemOrange
    let row = NSStackView(views: [image, text])
    row.orientation = .horizontal
    row.alignment = .firstBaseline
    row.spacing = 6
    row.isHidden = true
    return (row, text)
  }

  /// The sheet's view: `views` stacked top to bottom, each the column's full width, with
  /// the padding round them; the width fixed, the height theirs.
  static func column(_ views: [NSView], width: CGFloat) -> NSView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    let inner = width - 2 * padding
    for view in views {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      if let field = view as? NSTextField { field.preferredMaxLayoutWidth = inner }
    }
    let container = NSView()
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      container.widthAnchor.constraint(equalToConstant: width),
      stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: padding),
      stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -padding),
      stack.topAnchor.constraint(equalTo: container.topAnchor, constant: padding),
      stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -padding),
    ])
    return container
  }
}
