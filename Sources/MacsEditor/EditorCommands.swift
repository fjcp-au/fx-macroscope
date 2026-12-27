import AppKit

/// The editor's menu items, and the Edit menu's Cut and Copy: their target, acting on the
/// editor that has the key window's focus (`focused`).
/// - **Edit's case changes** (v1.93.0, the human's keys): Make Upper Case ⇧⌘U and Make Lower
///   Case ⌘L, a section of their own in Edit (no submenu, no Capitalize: the tour's
///   finding 30).
/// - **Edit › Indent ⌘] and Outdent ⌘[** (v1.94.0): every line the selection touches.
/// - **Cut and Copy** (v1.94.0): in an editor with nothing selected, the whole line.
///   STTextView greys them out with nothing selected, and a subclass can't change its
///   validation, so the items target this instead; anywhere else they go down the
///   responder chain and validate as before.
/// The editor's own items are enabled only for an editor that takes typing: not a reader's
/// view, the merge view's sides or a transcript's composer.
@MainActor
package final class EditorCommands: NSObject, NSMenuItemValidation {
  package static let shared = EditorCommands()

  /// Edit's case-change items: title, action, key and modifiers.
  package static let transformations: [(String, Selector, String, NSEvent.ModifierFlags)] = [
    ("Make Upper Case", #selector(makeUpperCase(_:)), "u", [.command, .shift]),
    ("Make Lower Case", #selector(makeLowerCase(_:)), "l", .command),
  ]

  /// The Edit menu's indent items.
  package static let indenting: [(String, Selector, String, NSEvent.ModifierFlags)] = [
    ("Indent", #selector(indent(_:)), "]", .command),
    ("Outdent", #selector(outdent(_:)), "[", .command),
  ]

  /// One of this target's menu items.
  package static func item(_ spec: (String, Selector, String, NSEvent.ModifierFlags)) -> NSMenuItem {
    let item = NSMenuItem(title: spec.0, action: spec.1, keyEquivalent: spec.2)
    item.keyEquivalentModifierMask = spec.3
    item.target = shared
    return item
  }

  /// The editor to act on: the key window's focused text view, if it's an editor's.
  package var focused: () -> EditorTextView? = {
    NSApp.keyWindow?.firstResponder as? EditorTextView
  }

  /// What the responder chain would send `action` to (a stand-in in tests).
  package var chainTarget: (Selector, NSMenuItem) -> AnyObject? = { action, item in
    NSApp.target(forAction: action, to: nil, from: item) as AnyObject?
  }

  package func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(copy(_:)), #selector(cut(_:)):
      if let editor = focused() {
        let hasText = !editor.plainText.isEmpty
        return item.action == #selector(copy(_:)) ? hasText : hasText && editor.isEditable
      }
      guard let action = item.action, let target = chainTarget(action, item) else { return false }
      if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
      if let validator = target as? NSUserInterfaceValidations {
        return validator.validateUserInterfaceItem(item)
      }
      return true
    default:
      return focused()?.isEditable == true
    }
  }

  @objc package func copy(_ sender: Any?) {
    if let editor = focused() {
      editor.copy(sender)
    } else {
      NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: sender)
    }
  }

  @objc package func cut(_ sender: Any?) {
    if let editor = focused() {
      editor.cut(sender)
    } else {
      NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: sender)
    }
  }

  @objc package func indent(_ sender: Any?) { focused()?.indentLines() }

  @objc package func outdent(_ sender: Any?) { focused()?.outdentLines() }

  @objc package func makeUpperCase(_ sender: Any?) {
    focused()?.transformSelection(named: "Make Upper Case") { $0.localizedUppercase }
  }

  @objc package func makeLowerCase(_ sender: Any?) {
    focused()?.transformSelection(named: "Make Lower Case") { $0.localizedLowercase }
  }
}
