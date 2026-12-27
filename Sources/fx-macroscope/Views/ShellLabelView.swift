import MacroHarness
import MacsModel
import MacsSharedCore
import MacsSharedSwiftUI
import MacsTerminal
import SwiftUI

/// A shell's label, as the sidebar's shell rows and the transcript's shell rows say it: the
/// `terminal` symbol and the shell's label, else the name derived from its id
/// (`[cog]sandboxed`, `[cog]sandboxed-2`); the unsandboxed shell `!` (never labelled on the
/// wire) is `unsandboxed` with the yellow triangle after it (`UnsandboxedMark`, macs-16;
/// fx-agents-arch `docs/2026-12-01-shell-names-design.md`, macs-1; plain, with no `-1`,
/// since item 141117).
struct ShellLabelView: View {
  let name: String
  /// The shell's label (`HarnessShell.label`, scki 7.2.0), shown in place of its derived name.
  var label: String? = nil
  /// The shell number's font; the tabs' callout monospaced unless a transcript row passes
  /// its own (`TranscriptStyle.mono`).
  var font: Font = .system(.callout, design: .monospaced)

  /// The unsandboxed shell's name.
  static func isUnsandboxed(_ name: String) -> Bool { UnsandboxedMark.marks(shell: name) }

  /// What a shell is shown as: its label, else the name derived from its id
  /// (`HarnessShell.shownName`): `sandboxed`, `sandboxed-2`, and `!` always `unsandboxed`. It is the
  /// tools' handle, as an agent types it.
  static func shown(_ name: String, label: String?) -> String {
    HarnessShell.shownName(name, label: label)
  }

  /// The label as words, for tooltips and accessibility; `!` is never shown as text.
  static func words(_ name: String, label: String? = nil) -> String {
    "Shell \(shown(name, label: label))"
  }

  /// The close button's tooltip.
  static func closeWords(_ name: String, label: String? = nil) -> String {
    "Close shell \(shown(name, label: label))"
  }

  /// A shell's title beside its agent's, for a slot's header and tab and the main
  /// column's (`macs/engineer · sandboxed-2`); `name` is what to show, the shell's `displayName`.
  static func title(agent: String, shell name: String) -> String {
    agent.isEmpty ? "shell \(name)" : "\(agent) · \(name)"
  }

  /// The same, from the shell's id and label (`engineer · unsandboxed`).
  static func title(agent: String, name: String, label: String?) -> String {
    title(agent: agent, shell: shown(name, label: label))
  }

  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: SidebarSymbols.shell)
      Text(Self.shown(name, label: label)).font(font)
      UnsandboxedMarkImage(shell: name)
    }
    .foregroundStyle(Color.primary)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.words(name, label: label))
  }
}
