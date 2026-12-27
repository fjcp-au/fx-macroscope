import Foundation
import MacsModel
import MacsSharedCore

/// Why an asleep agent still shows under the Active filter (item 122247): the row's tooltip
/// names the reasons, and the debug log notes them when they change. The reasons are
/// scopekit's (`AgentFilter.staysListedReasons`), the same rule the filter lists by.
extension AppModel {
  /// The tooltip line for `reasons`: "Asleep, kept in the list: asking, has mail"; nil when
  /// there are none. The words keep the order the reasons come in; `state` names the agent's
  /// state ("Idle", "Asleep"; 003050).
  static func staysListedNote(_ reasons: [AgentFilter.Reason], state: String = "Asleep") -> String? {
    guard !reasons.isEmpty else { return nil }
    let words = reasons.map { reason in
      switch reason {
      case .selected: "selected"
      case .asking: "asking"
      case .hasMail: "has mail"
      case .hasReminder: "has a reminder"
      case .hasRunningShell: "has a running shell"
      }
    }
    return "\(state), kept in the list: " + words.joined(separator: ", ")
  }

  /// The State column's words for an asleep agent with a reminder (091827).
  nonisolated static let asleepWithReminderWords = "Asleep (with a reminder)"

  /// Whether `session` is asleep and has a reminder: Active lists it for that only while idle
  /// agents are shown (000131), so its icon and its state's words say so (091827), under every
  /// filter.
  func isAsleepWithReminder(_ session: Session) -> Bool {
    session.kind == .microAgent && session.agentState == .asleep
      && hasReminders(stamp: session.stamp)
  }

  /// `icon` for `session`: an asleep agent with a reminder wears an alarm clock where the
  /// moon was; any other icon stays as it is.
  func rowIcon(_ icon: RowIconLook?, of session: Session) -> RowIconLook? {
    guard isAsleepWithReminder(session), var look = icon else { return icon }
    look.badge = .bare("alarm.fill", .idle)
    return look
  }

  /// `level3` for `session`: an asleep agent with a reminder reads "Asleep (with a reminder)".
  func level3(_ level3: SessionRowPresentation.Level3, of session: Session)
    -> SessionRowPresentation.Level3
  {
    isAsleepWithReminder(session) ? .words(Self.asleepWithReminderWords) : level3
  }

  /// The reasons `session` stays under Active, only while that filter is on; empty
  /// otherwise (an awake agent, or an asleep one the filter drops). Notes a change of them
  /// in the debug log.
  func staysListedReasons(of session: Session) -> [AgentFilter.Reason] {
    let reasons =
      macroWindow.agentFilter == .active
      ? AgentFilter.staysListedReasons(
        sidebarFacts(session), showsIdle: macroWindow.showsIdleAgents) : []
    if (keptAsleepReasons[session.id] ?? []) != reasons {
      keptAsleepReasons[session.id] = reasons.isEmpty ? nil : reasons
      if !reasons.isEmpty {
        log.debug("asleep agent kept under Active: \(session.title) reasons=\(reasons)")
      }
    }
    return reasons
  }
}
