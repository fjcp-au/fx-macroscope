import AppKit
import EditorCore

/// ⌘J's bar: "Go to line" and a field taking `42` or `42:17`; Return goes there, Esc
/// closes it. AppKit (macs-5): it observes `jump`; the pane hides it while it's closed.
@MainActor
package final class EditorJumpBarView: NSView {
  private let jump: EditorJump
  private let go: (EditorPlace) -> Void
  private let cancel: () -> Void
  private let field = EditorBarField(placeholder: "42 or 42:17")
  private var focusRequest: Int
  private var isTornDown = false

  package init(
    jump: EditorJump, go: @escaping (EditorPlace) -> Void, cancel: @escaping () -> Void
  ) {
    self.jump = jump
    self.go = go
    self.cancel = cancel
    focusRequest = jump.focusRequest
    super.init(frame: .zero)
    field.onChange = { jump.entry = $0 }
    field.onSubmit = { [weak self] in self?.submit() }
    field.onCancel = { cancel() }
    field.widthAnchor.constraint(lessThanOrEqualToConstant: 160).isActive = true
    let width = field.widthAnchor.constraint(equalToConstant: 160)
    width.priority = .defaultLow
    width.isActive = true
    let done = EditorBarButton(title: "Done") { cancel() }
    editorBarPin(
      editorBarRow([editorBarLabel("Go to line"), field, editorBarSpacer(), done]), in: self)
    editorObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Stops its observing: the pane is going.
  package func tearDown() { isTornDown = true }

  private func submit() {
    guard let place = jump.place else { return }
    jump.hide()
    go(place)
  }

  private func apply() {
    field.show(text: jump.entry, invalid: jump.isInvalid)
    field.toolTip = jump.isInvalid ? "A line, or a line and a column: 42 or 42:17" : nil
    if jump.isShown, jump.focusRequest != focusRequest {
      focusRequest = jump.focusRequest
      field.focusSoon()
    }
  }

  /// Takes the keyboard: the pane calls it when it shows the bar.
  package func focus() { field.focusSoon() }

  override package func cancelOperation(_ sender: Any?) { cancel() }
}
