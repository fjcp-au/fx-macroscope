import AppKit
import EditorCore

// The Mac's end of find's shared string: the system's find pasteboard, shared with every
// app's ⌘E and ⌘G. `EditorFind` (in EditorCore, which has no AppKit) takes it as
// `sharedFind`; `EditorTextController` connects it.

extension EditorFind.SharedFind {
  /// The system's find pasteboard.
  package static var macFindPasteboard: EditorFind.SharedFind {
    pasteboard(NSPasteboard(name: .find))
  }

  /// A pasteboard as the shared find string (the tests pass a private one).
  package static func pasteboard(_ pasteboard: NSPasteboard) -> EditorFind.SharedFind {
    EditorFind.SharedFind(
      read: { pasteboard.string(forType: .string) },
      write: { string in
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
      })
  }
}
