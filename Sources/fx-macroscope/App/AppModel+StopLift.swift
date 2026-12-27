import Foundation
import MacsModel
import MacsSharedCore

/// Starting a stopped agent lifts its stop (macs-10, item 101150; fx-agents-arch's
/// `docs/2026-12-04-agent-start-stop-restore-design.md`): Start, Restart or Wake on an
/// agent another agent stopped first warns, naming who stopped it and when. A confirmed
/// request carries `lift_stop`. The human's own stop gets no warning, and its request carries
/// `lift_stop` too. Other starts (a restored window, a file opened) leave it out.
/// The verb and the question live in scopekit's `MacsSharedCore`, so FXIsoscope asks the same
/// words (082039, 082040).

extension StopLiftVerb {
  /// The verb a menu item lifts a stop with; nil for any other item.
  init?(_ item: AgentItem) {
    switch item {
    case .start: self = .start
    case .restart: self = .restart
    case .wake: self = .wake
    default: return nil
    }
  }
}

extension AppModel {
  /// The warning `verb` on `subjects` needs, or nil when none of them has a stop another
  /// agent set (none, or only the human's).
  func stopLiftQuestion(
    _ verb: StopLiftVerb, on subjects: [AgentSubject], now: Date = Date(),
    calendar: Calendar = .current
  ) -> StopLiftQuestion? {
    let lines = subjects.compactMap { subject -> StopLiftQuestion.Line? in
      guard let stop = agentStop(of: subject), stop.by != "felix" else { return nil }
      return StopLiftQuestion.Line(
        agent: stopLiftName(of: subject), stopper: stopperName(stop.by),
        at: stop.at.map { StopLiftQuestion.time($0, now: now, calendar: calendar) })
    }
    return lines.isEmpty ? nil : StopLiftQuestion(verb: verb, lines: lines)
  }

  /// Whether `subject`'s request lifts a stop: it has one, the human's or an agent's. Asked
  /// after any warning was confirmed.
  func liftsStop(_ subject: AgentSubject) -> Bool { agentStop(of: subject) != nil }

  /// Asks `confirm` when `verb` on `subjects` lifts another agent's stop: true to go on
  /// (no warning needed, or confirmed), false on Cancel. `asked` says whether it was shown.
  func confirmStopLift(
    _ verb: StopLiftVerb, on subjects: [AgentSubject],
    confirm: @MainActor (StopLiftQuestion) -> Bool
  ) -> (proceed: Bool, asked: Bool) {
    guard let question = stopLiftQuestion(verb, on: subjects) else { return (true, false) }
    return (confirm(question), true)
  }

  /// The stopped agent as the warning names it: a folder agent's `CODE/NAME`, else its
  /// title.
  private func stopLiftName(of subject: AgentSubject) -> String {
    switch subject {
    case .session(let id):
      guard let session = store.session(id) else { return "the agent" }
      return agentAddress(of: session)
        ?? UntrustedText.display(session.title, max: UntrustedText.displayNameMax) ?? "the agent"
    }
  }

  /// `CODE/NAME` for a folder agent: its microspace's mail code, and its slug or short id.
  func agentAddress(of session: Session) -> String? {
    guard let root = store.microspace(session.microspaceID)?.url, let code = readMailAddress(root),
      let name = session.conversationSlug ?? session.conversationShortID ?? session.stamp
    else { return nil }
    return "\(code)/\(name)"
  }

  /// The stopper `by` (`CODE/STAMP`) as `CODE/NAME` when an agent of this window has that
  /// address; else as it came, through `UntrustedText`. Empty: another agent, unnamed.
  private func stopperName(_ by: String) -> String {
    guard let slash = by.firstIndex(of: "/") else { return Self.shownStopper(by) }
    let code = String(by[..<slash])
    let stamp = String(by[by.index(after: slash)...])
    for microspace in store.microspaces where microspace.url.flatMap(readMailAddress) == code {
      if let session = store.sessions(in: microspace.id).first(where: { $0.stamp == stamp }),
        let address = agentAddress(of: session)
      {
        return address
      }
    }
    return Self.shownStopper(by)
  }

  /// A stopper no row names, as MICA sent it: shown as untrusted text.
  private static func shownStopper(_ by: String) -> String {
    UntrustedText.display(by, max: UntrustedText.displayNameMax) ?? "Another agent"
  }
}
