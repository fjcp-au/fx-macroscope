import AppKit
import SwiftTerm

/// A second view's emulator (a folder shell shown in more than one place,
/// `ShellTerminalView`): it draws, and takes keystrokes, mouse reports and pastes (which
/// reach its delegate directly), but what the emulator says back of itself (SwiftTerm's
/// `send(source: Terminal, …)`: the answer to a status query, a cursor report) goes
/// nowhere, since another view has answered already.
package final class MirrorTerminalView: TerminalView {
  package nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {}

  /// The view is about to be resized, which may reflow its rows (a shell pane's margin
  /// remembers which line each row kind is on).
  var onWillResize: (() -> Void)?

  package override func setFrameSize(_ newSize: NSSize) {
    if newSize != frame.size { onWillResize?() }
    super.setFrameSize(newSize)
  }
}
