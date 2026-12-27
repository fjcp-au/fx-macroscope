import AppKit
import Foundation
import MacsModel
import MacsSharedCore

/// The agent an Agent menu item or a row's agent item acts on: a folder agent's row (live
/// or inactive), an agent attached to a file among them. A file runs no agent of its own
/// (103935).
enum AgentSubject: Equatable {
  case session(Session.ID)
}

/// The items one agent offers, in the order and groups of an agent row's right-click menu
/// (the Agent menu has its own order since the menus redesign, `AgentMenuOwner.lines`;
/// fx-agents-arch's `docs/2026-11-30-macroscope-agent-menus-design.md`,
/// macs-a; grouped by their commands' `MenuGroup` since the right-click menus design's step
/// 5): what the agent is doing, then its settings as ticks, then its file, then Move to Bin
/// and Archive. No item changes its name between two states: Start and Restart, Sleep and
/// Wake, Stop After This Turn and Carry On are two fixed items each, the one that doesn't
/// apply greyed out. An item that doesn't apply is greyed out, not hidden; the exceptions
/// (`AppModel.offers(_:for:)`) are the stops before a harness that offers them (as-macs-3),
/// and Archive but for a folder agent before a harness that offers it (macs-6).
///
/// - **Gone** (the menus redesign, macs-15): Use Emergency Provider (its slash commands stay),
///   Move to New Window, Rename Agent… (File › Rename… does it) and Make a New Agent from
///   This Copy.
enum AgentItem: CaseIterable {
  /// What the agent is doing. `start` also starts an agent held by a usage limit, at once
  /// (what Try Now did, macs-7); `stopAfterTurn` is Stop After This Turn, `stop` is Stop
  /// Now, and `carryOn` lifts a stop (the agent-states design).
  case start, restart, putToSleep, wake, stopAfterTurn, carryOn, stop
  /// Its settings, as ticks: Keep Awake (`/stay-awake-on` and `-off`, scopekit 10.2.0) and
  /// Receive Mail (the microspace's mail recipient).
  case keepAwake, receiveMail
  /// Its file: Attach to File… and Detach from File (macs-15).
  case attachToFile, detach
  /// Move to Bin (was Move Agent to Bin…, 084233), then Archive (macs-6), which asks
  /// nothing: nothing is lost. Neither is in the Agent menu: File › Move to Bin and File ›
  /// Archive do them; a row's right-click has them, and a dormant agent's row (macs-41).
  case delete, archive

  /// The menu's group, its command's (`RowCommand.group`): a divider sits between groups.
  var group: MenuGroup { command.group }

  /// A tick item: ticked while the setting is on (`AppModel.isChosen`), and choosing it
  /// flips the setting. Receive Mail also shows a dash (`AppModel.isDashed`)
  /// on an agent that is the recipient only by default.
  var isTick: Bool {
    switch self {
    case .keepAwake, .receiveMail: true
    default: false
    }
  }

  /// An item that acts on one agent alone: greyed out in the menu bar while several rows
  /// are selected (`AppModel.selectOneNote`), as the multiple selection has no such action.
  var needsOneAgent: Bool {
    switch self {
    case .keepAwake, .receiveMail, .attachToFile, .detach: true
    default: false
    }
  }

  /// The items of each group, in the groups' order and, within a group, in their
  /// commands' rank; no empty group.
  static var groups: [[AgentItem]] {
    MenuGroup.allCases.compactMap { group in
      let items = allCases.filter { $0.group == group }.sorted { $0.command < $1.command }
      return items.isEmpty ? nil : items
    }
  }
}

extension AppModel {
  /// Why an agent's row can't be renamed when the window's harness doesn't offer
  /// `rename-conversation` (an older fx-macroharness, or none yet).
  nonisolated static let renameNote = "Renaming an agent needs the harness's support"
  /// Why an attached agent's row can't be renamed: its name is its file's.
  nonisolated static let renameFileNote = "A file's agent is named by its file"
  /// Why Sleep is greyed out for an agent kept awake.
  nonisolated static let keptAwakeNote = "It is kept awake: untick Keep Awake first"
  /// Why Keep Awake is greyed out: no running MICA that offers it.
  nonisolated static let keepAwakeNote = "Keep Awake needs a running agent whose MICA offers it"
  /// Why an item is greyed out for a shell (its row or its window, in the menu bar).
  nonisolated static let notForShellNote = "Not for a shell"
  /// Why an item is greyed out in the menu bar while several rows are selected.
  nonisolated static let selectOneNote = "Select one agent"
  /// Why Stop Now is greyed out on an agent stopped after its turn.
  nonisolated static let stoppedNote = "It has stopped after its turn: Carry On or Restart it"
  /// Why Stop After This Turn is greyed out while a stop is on the agent.
  nonisolated static let stopOnNote = "A stop is already on it"
  /// Why Carry On is greyed out with no stop on the agent.
  nonisolated static let noStopNote = "No stop is on it"
  /// Move to Bin: File › Move to Bin's title, a file's, a folder's or an agent's.
  nonisolated static let moveToBinTitle = "Move to Bin"

  /// The selected row's agent: a file's live attached agent, or none (103935); else a folder
  /// agent's row (live or inactive).
  var selectedAgent: AgentSubject? {
    if let id = macroWindow.selectedViewerID { return attachedAgentSubject(ofViewer: id) }
    return store.selectedSessionID.map { .session($0) }
  }

  /// The first live agent attached to a viewer's file, as a subject; nil when none is.
  func attachedAgentSubject(ofViewer id: ViewerSession.ID) -> AgentSubject? {
    guard let viewer = viewer(id) else { return nil }
    let first = primaryViewer(of: viewer)
    return attachedAgents(ofFile: first.path, in: first.microspaceID).first.map { .session($0.id) }
  }

  /// The item's title: one set, the same in the menu bar and on a row (the agent menus
  /// design's decision 7; Sleep, Receive Mail and Detach from File since the menus
  /// redesign). Move to Bin and Archive are the File menu's titles (macs-15).
  nonisolated static func title(of item: AgentItem) -> String {
    switch item {
    case .start: "Start"
    case .restart: "Restart"
    case .putToSleep: "Sleep"
    case .wake: "Wake"
    case .stopAfterTurn: "Stop After This Turn"
    case .carryOn: "Carry On"
    case .stop: "Stop Now"
    case .keepAwake: "Keep Awake"
    case .receiveMail: "Receive Mail"
    case .attachToFile: "Attach to File\u{2026}"
    case .detach: "Detach from File"
    case .delete: moveToBinTitle
    case .archive: AppModel.archiveTitle
    }
  }

  /// A shell's agent, by the shell's owner (`ShellPlace.owner`): its agent's row; nil when
  /// the store has no such agent.
  func shellAgent(_ owner: UUID) -> AgentSubject? {
    store.session(owner) != nil ? .session(owner) : nil
  }

  /// The agent's emergency provider (em-macs-1): its row's (from its summary or listing).
  func agentEmergency(of subject: AgentSubject?) -> AgentEmergency {
    switch subject {
    case .session(let id): store.session(id)?.emergency ?? AgentEmergency()
    case nil: AgentEmergency()
    }
  }

  /// The item is in the agent's menus at all. Every item is, greyed where it doesn't
  /// apply, except Stop After This Turn and Carry On before a harness that offers them
  /// (as-macs-3), and Archive but for a folder agent before a harness that offers it
  /// (macs-6). The menus hide a group whose items are all hidden, with its divider.
  func offers(_ item: AgentItem, for subject: AgentSubject?) -> Bool {
    switch item {
    case .stopAfterTurn, .carryOn:
      return offersAgentStop
    case .archive:
      return offersArchive(for: subject)
    default:
      return true
    }
  }

  /// The agent is asleep (the wire's paused): Wake applies, not Sleep.
  func isPaused(_ subject: AgentSubject?) -> Bool {
    switch subject {
    case .session(let id): isSessionPaused(id)
    case nil: false
    }
  }

  /// The agent's conversation pane: where Keep Awake is kept and sent.
  func agentPane(of subject: AgentSubject?) -> ProtocolPane? {
    switch subject {
    case .session(let id): pane(for: id) as? ProtocolPane
    case nil: nil
    }
  }

  /// The agent is kept awake: Keep Awake is ticked.
  func staysAwake(_ subject: AgentSubject?) -> Bool {
    agentPane(of: subject)?.staysAwake == true
  }

  /// The agent's recipient mark: nominated (set by hand) or followed (by default); nil
  /// when it isn't its microspace's mail recipient.
  func recipientMark(of subject: AgentSubject?) -> MailRecipientMark? {
    switch subject {
    case .session(let id): store.session(id).flatMap { mailRecipientMark($0) }
    case nil: nil
    }
  }

  /// The item is a tick and its setting is on: ticked. Keep Awake is not ticked until its
  /// MICA offers it; Receive Mail is ticked only on a recipient set by hand.
  func isChosen(_ item: AgentItem, for subject: AgentSubject?) -> Bool {
    switch item {
    case .keepAwake: agentPane(of: subject)?.canStayAwake == true && staysAwake(subject)
    case .receiveMail: recipientMark(of: subject) == .nominated
    default: false
    }
  }

  /// The item shows a dash rather than a tick: Receive Mail on an agent that is
  /// the recipient only by default (followed). Choosing it sets it by hand.
  func isDashed(_ item: AgentItem, for subject: AgentSubject?) -> Bool {
    item == .receiveMail && recipientMark(of: subject) == .followed
  }

  /// The item would do something for this agent now.
  func canDo(_ item: AgentItem, on subject: AgentSubject?) -> Bool {
    switch subject {
    case .session(let id): canDo(item, onSession: id)
    case nil: false
    }
  }

  private func canDo(_ item: AgentItem, onSession id: Session.ID) -> Bool {
    guard let session = store.session(id) else { return false }
    let inactive = session.state == .inactive
    switch item {
    case .start:
      return limitedEntry(for: .session(id)) != nil || (inactive && !session.activeElsewhere)
    // Greyed while Start holds a queued entry, so ⇧⌘R has one enabled item by construction.
    case .restart:
      return !inactive && limitedEntry(for: .session(id)) == nil && canRestartSession(id)
    case .putToSleep: return !inactive && !isPaused(.session(id)) && canPauseSession(id)
    case .wake:
      if inactive { return false }
      return isSessionPaused(id) && canUnpauseSession(id)
    case .stop: return !inactive && !isAgentStopped(.session(id))
    case .stopAfterTurn: return canStopAfterTurn(.session(id))
    case .carryOn: return canCarryOn(.session(id))
    case .keepAwake:
      return !inactive && (pane(for: id) as? ProtocolPane)?.canStayAwake == true
    case .receiveMail:
      return hasMicrobox(session.microspaceID) && session.conversationID != nil
    case .attachToFile: return canAttachToFile(.session(id))
    case .detach: return canDetach(.session(id))
    case .delete: return session.isConversationRow && !session.activeElsewhere
    case .archive: return canArchiveSession(id)
    }
  }

  /// Why the item is greyed out, when there's something to say; Start's on an agent held
  /// by a usage limit says what it will do (`startHeldNote`).
  func note(for item: AgentItem, on subject: AgentSubject?) -> String {
    if item == .start, let subject, limitedEntry(for: subject) != nil { return Self.startHeldNote }
    switch (item, subject) {
    case (.start, .session(let id)) where store.session(id)?.activeElsewhere == true:
      return "Another MICA has this agent"
    case (.putToSleep, _) where staysAwake(subject) && !isPaused(subject):
      return Self.keptAwakeNote
    case (.keepAwake, _): return Self.keepAwakeNote
    case (.receiveMail, .session(let id)):
      guard let session = store.session(id) else { return "" }
      if !hasMicrobox(session.microspaceID) { return "No Macromail in this microspace" }
      return session.conversationID == nil ? "No conversation yet" : ""
    case (.attachToFile, .some(let subject)), (.detach, .some(let subject)):
      return attachNote(for: item, on: subject)
    case (.stop, _) where isAgentStopped(subject): return Self.stoppedNote
    case (.stopAfterTurn, _), (.carryOn, _):
      // An inactive agent with a listed stop can carry on too (110258).
      if !agentRuns(subject) && agentStop(of: subject) == nil { return "" }
      if item == .stopAfterTurn && agentStop(of: subject) != nil { return Self.stopOnNote }
      if item == .carryOn && agentStop(of: subject) == nil { return Self.noStopNote }
      if isCopy(subject) { return Self.copyStopNote }
      return controlAddress(of: subject) == nil ? Self.agentStopNote : ""
    case (.archive, .session(let id)): return archiveNote(forSession: id)
    default: return ""
    }
  }

  /// The tooltip of an Agent menu item (the menu bar's; a row's right-click item keeps its
  /// own `help`): the note of a greyed-out item, and Start's on an agent held by a usage
  /// limit; nil for none.
  func tip(for item: AgentItem, on subject: AgentSubject?) -> String? {
    let note = note(for: item, on: subject)
    if note.isEmpty { return nil }
    return !canDo(item, on: subject) || note == Self.startHeldNote ? note : nil
  }

  /// Does the item, when it applies; the single-row calls, with their own questions. Start,
  /// Restart and Wake on an agent another agent stopped warn first (`confirmLift`; macs-10),
  /// which stands in for Restart's own question; any stop goes with the request as
  /// `lift_stop`.
  func perform(
    _ item: AgentItem, on subject: AgentSubject?,
    confirmLift: @MainActor (StopLiftQuestion) -> Bool = { confirmModal($0) }
  ) {
    guard let subject, canDo(item, on: subject) else { return }
    // Held by a usage limit: start its resume entry now; else as any stopped agent.
    if item == .start, startHeld(subject) { return }
    var lift = false
    var asked = false
    if let verb = StopLiftVerb(item) {
      let answer = confirmStopLift(verb, on: [subject], confirm: confirmLift)
      guard answer.proceed else { return }
      asked = answer.asked
      lift = liftsStop(subject)
    }
    let warned = asked
    let askRestart: @MainActor (RestartSessionQuestion) -> Bool = { warned || confirmRestart($0) }
    switch (item, subject) {
    case (.start, .session(let id)): _ = startConversation(id, liftStop: lift)
    case (.restart, .session(let id)): restartSession(id, liftStop: lift, confirm: askRestart)
    case (.putToSleep, .session(let id)): pauseSession(id)
    case (.wake, .session(let id)):
      unpauseSession(id, liftStop: lift)
    case (.stop, .session(let id)): stopSession(id)
    case (.stopAfterTurn, _): stopAfterTurn(subject)
    case (.carryOn, _): carryOn(subject)
    case (.keepAwake, _): agentPane(of: subject)?.setStaysAwake(!staysAwake(subject))
    // A tick (set by hand) is released; a dash or no mark is set by hand.
    case (.receiveMail, .session(let id)):
      if isChosen(.receiveMail, for: subject) {
        releaseMailRecipient(id)
      } else {
        makeMailRecipient(id)
      }
    case (.attachToFile, _): chooseFileToAttach(subject)
    case (.detach, _): detach(subject)
    case (.delete, .session(let id)): askDeleteConversation(id)
    case (.archive, .session(let id)): archiveConversation(id)
    }
  }
}
