import AppKit
import MacroHarness
import SwiftUI

/// The unsandboxed shell's mark (macs-16, 101631): the yellow triangle after the shell's
/// name, wherever a name is shown: the list's row, a tab, the shell's label, a slot's
/// header. The cog before the name keeps its colours and has no badge. Each place takes
/// the mark from here.
enum UnsandboxedMark {
  /// The triangle.
  static let symbol = SidebarSymbols.unsandboxedShell
  /// Its tooltip.
  static let help = "Runs outside the sandbox"
  /// Its colour: the caution yellow (`StatusTone.caution`), dynamic, so it follows the
  /// appearance.
  static let color = NSColor.systemYellow

  /// Whether the shell runs outside the sandbox, by its name.
  static func marks(shell name: String) -> Bool { name == HarnessShell.unsandboxedName }

  /// The mark after a shell's name: the triangle for the unsandboxed shell, else none.
  static func after(shell name: String) -> String? { marks(shell: name) ? symbol : nil }
}

/// The mark, drawn after a shell's name in SwiftUI: the triangle for the unsandboxed
/// shell, else nothing.
struct UnsandboxedMarkImage: View {
  let shell: String

  var body: some View {
    if let mark = UnsandboxedMark.after(shell: shell) {
      Image(systemName: mark)
        .foregroundStyle(Color(nsColor: UnsandboxedMark.color))
        .help(UnsandboxedMark.help)
    }
  }
}
