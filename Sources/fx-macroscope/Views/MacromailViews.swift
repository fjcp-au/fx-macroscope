import AppKit
import MacroHarness
import MacsSharedSwiftUI
import MacsSharedCore
import MamaProtocol
import SwiftUI

/// The sidebar's Mailer row, drawn as an agent's (backlog 20261124114954, the human
/// 24 Nov): the cog in the icon column (drawn by the sidebar, `symbol`), the name, then
/// the agents' fixed slots (`RowSlot`): the held count where an agent's background
/// commands go and the inboxes' total where its time goes. No status dot (the navigation
/// states design): the tray alone shows the mover's state, in column 1. No timeline: it
/// redraws only when the monitor changes.
///
/// - **Still SwiftUI:** the sidebar that hosts it moves to AppKit in a later step.
struct MacromailRow: View {
  let controller: MacromailController

  private var monitor: MacromailMonitor { controller.monitor }

  var body: some View {
    let presentation = MacromailPresentation(monitor.phase)
    let total = MacromailPresentation.inboxTotal(monitor.phase, boxes: monitor.microboxes)
    HStack(spacing: RowSlot.spacing) {
      Text(Self.title)
        .fontWeight(.medium)
        .lineLimit(1)
        .layoutPriority(1)
      Spacer(minLength: 4)
      Group {
        if monitor.heldCount > 0 {
          Text("\(monitor.heldCount)")
            .monospacedDigit()
            .padding(.horizontal, 5)
            .background(Capsule().fill(.orange.opacity(0.25)))
            .help("\(monitor.heldCount) held")
        }
      }
      .font(.caption)
      .rowSlot(.background)
      BlankRowSlots(.mail, through: .mail)
      // While it runs, the messages in every inbox (the human, 21 Nov: a count, not just
      // "Watching"), as a bare number in the time slot; the words are its help.
      Group {
        if let total {
          Text("\(total)")
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .help(MacromailPresentation.rowLabel(monitor.phase, boxes: monitor.microboxes))
        }
      }
      .rowSlot(.time)
      .font(.caption)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(Self.title), \(presentation.label), \(MacromailPresentation.rowLabel(monitor.phase, boxes: monitor.microboxes))"
    )
  }

  /// The row's icon, in the sidebar's icon column: the mailbox (tour finding 77); in
  /// column 1 its outline or filled form by its state (the navigation states design).
  static let symbol = "tray.2"
  static let filledSymbol = "tray.2.fill"
  /// The row's name: the Mailer; Macromail stays the feature's name.
  nonisolated static let title = "Mailer"
}

/// The Mailer row's context menu (still SwiftUI, with the sidebar, for now). A
/// right-click menu hides what doesn't apply (macs-13): Deliver Now while the mover is
/// stopped, and Restart and the Finder pair while there's no root (an unsaved macrospace).
struct MacromailActions: View {
  let model: AppModel

  var body: some View {
    let macromail = model.macromail
    if macromail.isRunning {
      Button("Deliver Now") { macromail.deliverNow() }
    }
    if let root = macromail.root {
      Button("Restart") { macromail.restart() }
      Divider()
      RevealItems(url: root)
    }
  }
}

/// The detail column while the Mailer row is selected: a thin wrapper round the
/// AppKit `MacromailPane` (item 113360), which follows the model itself.
struct MacromailPaneView: NSViewRepresentable {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  func makeNSView(context: Context) -> MacromailPane {
    MacromailPane(model: model, window: window)
  }

  func updateNSView(_ view: MacromailPane, context: Context) {
    view.place(inTab: context.environment.columnInTab)
  }

  static func dismantleNSView(_ view: MacromailPane, coordinator: ()) {
    view.tearDown()
  }

  /// The view's side inset: the column header's, so the note and the log start under
  /// the header's icon.
  static let inset: CGFloat = 8

  /// The header's mover label: its version, or a dash until it reports one.
  static func moverLabel(_ version: String?) -> String {
    "fx-macromail " + (version ?? "—")
  }
}

extension MacromailPresentation {
  /// The state's colour, for the row's state word, its pulse, and the pane's header.
  /// Watching is exactly an active session's gearshape colour (the human, 8 Nov).
  var colour: Color {
    switch tone {
    case .off, .ended: .secondary
    case .starting: .yellow
    case .watching: StatusTone.working.color
    case .holding: .orange
    case .failed: .red
    }
  }

  /// `colour` for the AppKit pane's header.
  var nsColour: NSColor {
    switch tone {
    case .off, .ended: .secondaryLabelColor
    case .starting: .systemYellow
    case .watching: NSColor(StatusTone.working.color)
    case .holding: .systemOrange
    case .failed: .systemRed
    }
  }
}
