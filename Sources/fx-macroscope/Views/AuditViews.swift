import MacroHarness
import MacsModel
import SwiftUI

/// The sidebar's Auditor row: its name, the unseen badge (`AuditSession.unseen`, hidden
/// at 0), and a red mark while the log looks altered. Not a session. The shield (red while
/// altered) is the row's icon, drawn by the sidebar.
struct AuditSidebarRow: View {
  let altered: Bool
  var badge: Int? = nil

  nonisolated static let title = "Auditor"

  var body: some View {
    // In the agents' fixed slots (`RowSlot`, backlog 20261126223429): the badge where the
    // Mailer row's held count is, the altered mark in the state column.
    HStack(spacing: RowSlot.spacing) {
      Text(Self.title)
        .fontWeight(.medium)
        .lineLimit(1)
        .layoutPriority(1)
      Spacer(minLength: 4)
      Group {
        if let badge {
          Text("\(badge)")
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 5)
            .background(Capsule().fill(.orange.opacity(0.25)))
            .help("Notable entries not yet seen")
        }
      }
      .rowSlot(.background)
      BlankRowSlots(.mail, through: .time)
      Group {
        if altered {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
            .help("The audit log looks altered, or its anchor was deleted")
        }
      }
      .rowSlot(.state)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.accessibilityLabel(altered: altered, badge: badge))
  }

  static func accessibilityLabel(altered: Bool, badge: Int?) -> String {
    var parts = [title]
    if altered { parts.append(AuditPaneView.alteredTitle) }
    if let badge { parts.append("\(badge) unseen") }
    return parts.joined(separator: ", ")
  }
}

/// The detail column while the Auditor row is selected: a thin wrapper round the
/// AppKit `AuditPane` (item 113360), which follows the model itself.
struct AuditPaneView: NSViewRepresentable {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  static let alteredTitle = "Audit log altered"

  static let anchorMissingText =
    "The audit anchor was deleted: this Mac saved one, and its file is gone. Until you "
    + "accept, nothing is saved, and the next launch says so again."

  func makeNSView(context: Context) -> AuditPane {
    AuditPane(model: model, window: window)
  }

  func updateNSView(_ view: AuditPane, context: Context) {
    view.place(inTab: context.environment.columnInTab)
  }

  static func dismantleNSView(_ view: AuditPane, coordinator: ()) {
    view.tearDown()
  }
}

extension AuditEntryDetail {
  /// The link's title: "Show in Transcript" where the entry has a call id (the transcript
  /// opens at it), else "Open the Conversation"; title style, as a link's is.
  static func linkTitle(_ entry: AuditEntry) -> String {
    entry.callID == nil ? "Open the Conversation" : "Show in Transcript"
  }

  /// The link's help text.
  static func linkHelp(_ entry: AuditEntry) -> String {
    guard let callID = entry.callID else { return "Open this agent's conversation" }
    return "Open this agent's conversation at the call \(callID)"
  }

  /// The second link of a tool call's entry (design 133730): its agent's Tool Calls tab
  /// opens at the call. Nil for an entry with no call id.
  static func toolCallsLinkTitle(_ entry: AuditEntry) -> String? {
    entry.callID == nil ? nil : "Show in \(ToolCallsLook.rowTitle)"
  }

  /// The second link's help text.
  static func toolCallsLinkHelp(_ entry: AuditEntry) -> String {
    "Show the call \(entry.callID ?? "") in this agent's \(ToolCallsLook.rowTitle)"
  }
}
