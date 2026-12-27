import AppKit

/// Edit › Copy (⌘C) on the list (macs-14, the menu bar's home for a shell row's Copy
/// Command): while the list has the focus, the copy comes down the responder chain here
/// and copies the selected shell row's command, as the row's own Copy Command. Any other
/// selection copies its rows (item 103850); Copy is greyed when none has a file. A
/// focused terminal or text view answers ⌘C first, with its own selection.
extension ListNavigatorController: NSMenuItemValidation {
  @objc func copy(_ sender: Any?) {
    if let text = model.selectedShellCommand {
      ShellCommandLook.copy(text)
    } else {
      _ = copySelectedRows()
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard item.action == #selector(NSText.copy(_:)) else { return true }
    return model.selectedShellCommand != nil || canCopySelectedRows
  }
}
