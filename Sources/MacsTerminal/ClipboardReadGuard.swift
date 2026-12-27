import AppKit
import SwiftTerm

/// Sits between a terminal view and its process as the view's `terminalDelegate`,
/// forwarding everything except OSC 52 clipboard reads, which it denies. Without it,
/// anything printed in a pane (a prompt-injected model's answer, say) could ask for the
/// clipboard and have SwiftTerm type it back. SwiftTerm's `clipboardRead` is `public`, not
/// `open`, so a subclass can't override it; interposing the delegate is the only hook.
/// Clipboard writes and ⌘V pastes are unaffected.
///
/// Two kinds of view:
///
/// - a `LocalProcessTerminalView` (a shell this pane runs): forwarded to the view, which
///   is its own delegate and talks to its process
/// - a plain `TerminalView` (a shell that runs elsewhere, a harness terminal): there is no
///   local process, so keystrokes and sizes go to `onSend` and `onSizeChanged`, the title
///   and the OSC 7 directory to `onTitle` and `onDirectory`. It must be a plain view:
///   since SwiftTerm 1.99 a local view sends keystrokes straight to its own process
///   (`inputSender`), never through this delegate, so a harness shell got none of them.
@MainActor
package final class ClipboardReadGuard: TerminalViewDelegate {
  /// The local view, when the pane runs its shell itself; nil for a plain view.
  private weak var local: LocalProcessTerminalView?

  /// The folder a clicked relative path resolves against (`TerminalLink`); nil for none,
  /// as for a remote session.
  var workingDirectory: () -> String? = { nil }
  /// What a clicked link's action is carried out with: the system's, or a test's.
  var opener = LinkOpener.system
  /// Where keystrokes go instead of the view's own process, for a terminal whose shell
  /// runs elsewhere (a harness terminal). Nil: the local process.
  var onSend: ((ArraySlice<UInt8>) -> Void)?
  /// Where size changes go instead of the view's own process (which has none to size)
  /// for a terminal whose shell runs elsewhere. Nil: the local process.
  var onSizeChanged: ((_ cols: Int, _ rows: Int) -> Void)?
  /// The view scrolled (a shell pane's margin follows it).
  var onScrolled: (() -> Void)?
  /// Rows of the screen changed (output, a clear): what is under a still pointer may too.
  var onRangeChanged: (() -> Void)?
  /// A plain view's title (OSC 0/2); a local view tells its `processDelegate`.
  var onTitle: ((String) -> Void)?
  /// A plain view's OSC 7 payload; a local view tells its `processDelegate`.
  var onDirectory: ((String?) -> Void)?

  /// Installs the guard; the caller keeps it alive, because `terminalDelegate` is weak.
  init(installingOn view: TerminalView) {
    local = view as? LocalProcessTerminalView
    view.terminalDelegate = self
  }

  package func clipboardRead(source: TerminalView) -> Data? { nil }

  // MARK: Forwarded

  package func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    if let onSizeChanged {
      onSizeChanged(newCols, newRows)
    } else {
      local?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
  }

  package func setTerminalTitle(source: TerminalView, title: String) {
    if let local {
      local.setTerminalTitle(source: source, title: title)
    } else {
      onTitle?(title)
    }
  }

  package func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
    if let local {
      local.hostCurrentDirectoryUpdate(source: source, directory: directory)
    } else {
      onDirectory?(directory)
    }
  }

  package func send(source: TerminalView, data: ArraySlice<UInt8>) {
    if let onSend {
      onSend(data)
    } else {
      local?.send(source: source, data: data)
    }
  }

  package func scrolled(source: TerminalView, position: Double) {
    onScrolled?()
    local?.scrolled(source: source, position: position)
  }

  /// A cmd-clicked link goes through `TerminalLink` and the link policy (205003), never
  /// to SwiftTerm's default handler, which opens any scheme or file.
  package func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
    TerminalLink.open(link, workingDirectory: workingDirectory(), opener: opener)
  }

  package func bell(source: TerminalView) {
    if let local { local.bell(source: source) } else { NSSound.beep() }
  }

  /// OSC 52 writes: allowed, onto the general pasteboard, as the local view does.
  package func clipboardCopy(source: TerminalView, content: Data) {
    if let local {
      local.clipboardCopy(source: source, content: content)
    } else if let text = String(bytes: content, encoding: .utf8) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.writeObjects([text as NSString])
    }
  }

  package func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {
    local?.iTermContent(source: source, content: content)
  }

  package func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
    local?.rangeChanged(source: source, startY: startY, endY: endY)
    onRangeChanged?()
  }

  package func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
    local?.programStatusChanged(source: source, records: records)
  }

  // Kitty's clipboard protocol (OSC 5522): the local view's answers, else SwiftTerm's
  // defaults, which deny every service.

  package func kittyClipboardCapabilities(source: TerminalView) -> KittyClipboardCapabilities {
    local?.kittyClipboardCapabilities(source: source) ?? []
  }

  package func kittyClipboardAvailableMimeTypes(
    source: TerminalView, location: KittyClipboardLocation
  ) -> [String]? {
    local?.kittyClipboardAvailableMimeTypes(source: source, location: location)
  }

  package func kittyClipboardRead(
    source: TerminalView, location: KittyClipboardLocation, mimeType: String
  ) -> KittyClipboardReadResult? {
    local?.kittyClipboardRead(source: source, location: location, mimeType: mimeType)
  }

  package func kittyClipboardWrite(
    source: TerminalView, location: KittyClipboardLocation, content: KittyClipboardWriteContent
  ) -> KittyClipboardWriteResult {
    local?.kittyClipboardWrite(source: source, location: location, content: content) ?? .unsupported
  }

  package func kittyClipboardRequestPermission(
    source: TerminalView, request: KittyClipboardPermissionRequest
  ) -> KittyClipboardPermissionResult {
    local?.kittyClipboardRequestPermission(source: source, request: request) ?? .deny
  }
}
