import AppKit
import FXLog
import MacroHarness
import MacsSharedCore
import UserNotifications
import MacsModel
import MacsTerminal

private let log = FXLog.Logger(category: "attention")

/// Answers an approval chosen on a notification: the session, the ask's id, the verdict,
/// and who hears later how the harness took an answer that was sent.
typealias ApprovalDecide = (
  Session.ID, String, ApprovalVerdict, @escaping @MainActor (ApprovalOutcome) -> Void
) -> ApprovalAnswer

/// Tells the human that a session he isn't looking at is waiting for him, or that Macromail
/// is holding a message: a macOS notification plus the Dock badge. A protocol so
/// `AppModel` can be tested without the real services.
@MainActor
protocol AttentionNotifier: AnyObject {
  /// Called when a session's notification is clicked, with what it was about.
  var onActivate: ((AttentionClick) -> Void)? { get set }
  /// Called when a held message's notification is clicked, with the message's id.
  var onActivateHeld: ((String) -> Void)? { get set }
  /// Called when a mail notification is clicked, with the microspace that has mail.
  var onActivateMail: ((MicroSpace.ID) -> Void)? { get set }
  /// Called when an alert's notification is clicked, with the `seq` of its audit entry.
  var onActivateAlert: ((Int) -> Void)? { get set }
  /// Called when Sign In is chosen on an MCP server's banner, with the server's key (its
  /// URL). Never brings the app forward: the sign-in opens the browser.
  var onMcpSignIn: ((String) -> Void)? { get set }
  /// Called when an MCP server's banner is clicked, with the server's key.
  var onActivateMcp: ((String) -> Void)? { get set }
  /// Called when Approve, Approve for 5 Minutes or Deny is chosen on an approval's
  /// notification, with the session, the ask's id, the verdict and who hears how the
  /// harness took it. Answers the ask, or says why it couldn't; the notifier posts that,
  /// quietly, as it does a later refusal. Never brings the app forward.
  var onDecide: ApprovalDecide? { get set }
  /// Called when a session's notification that names its ask is dismissed (closed, not
  /// clicked), with the session and the ask's id. Never brings the app forward.
  var onDismiss: ((Session.ID, String) -> Void)? { get set }
  /// Called when a held message's notification is dismissed, with the message's id.
  var onDismissHeld: ((String) -> Void)? { get set }
  /// Called when the quiet "couldn't answer" note is posted, with the session, the ask's
  /// id and the note's title and body, so it is reported to the audit log.
  var onNotAnswered: ((Session.ID, String, String, String) -> Void)? { get set }
  /// True while the app is frontmost, when the selected session counts as seen.
  var isAppActive: Bool { get }
  /// `conversation` is the session's agent, where it has one, and `microspace` where it
  /// lives: a click made after the session has gone (a relaunch gives every session a new
  /// id) still finds the agent. Both, since a conversation's stamp is to the second and two
  /// microspaces can each start an agent in the same one.
  /// `ask` is the open ask's id, where the harness stamped one: a dismissal names it.
  func notify(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String?,
    title: String, body: String)
  /// As `notify`, for a session's open approval: the notification carries Approve and Deny
  /// buttons that answer the ask `ask`, and Approve for 5 Minutes between them when
  /// `fiveMinutes` (the approval offers it). A gate with choices of a kind that has a category
  /// (`choiceCategory`: `cold-resume`, `yes-no-cancel`) carries that category's buttons
  /// instead. Questions and every other ask use `notify`.
  func notifyApproval(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String,
    fiveMinutes: Bool, choiceCategory: String?, title: String, body: String)
  func withdraw(_ id: Session.ID)
  /// One notification per held message, identified by its id.
  func notifyHeld(_ messageID: String, title: String, body: String)
  func withdrawHeld(_ messageID: String)
  /// One notification per microspace with mail, apart from its sessions' asks.
  func notifyMail(_ microspaceID: MicroSpace.ID, title: String, body: String)
  func withdrawMail(_ microspaceID: MicroSpace.ID)
  /// One notification per alert (an audit entry that `isAlert`, macs-8), identified by its
  /// `seq`, so two windows hearing the same entry post one banner.
  func notifyAlert(seq: Int, title: String, body: String)
  /// One notification per account reset (a limited window of a Claude account other than
  /// the active one that has reset, em-macs-1), identified by `AccountReset.key`.
  func notifyAccountReset(key: String, title: String, body: String)
  /// One banner per OAuth MCP server that needs the human to sign in, identified by the server's
  /// key, with a Sign In button (fx-agents-arch's `2026-12-03-mcp-client-oauth-design.md`).
  func notifyMcpSignIn(key: String, title: String, body: String)
  func withdrawMcpSignIn(key: String)
  func setBadge(count: Int)
}

/// A click on a session's notification: the session it was posted for, the agent's
/// conversation and its microspace (nil for a session with no conversation, which is every
/// session but a folder agent's, and for a notification posted before they were carried),
/// and whether it was an approval's.
struct AttentionClick: Equatable, Sendable {
  var session: Session.ID
  var conversation: String?
  var microspace: MicroSpace.ID?
  var isApproval = false

  /// What is said when neither the session nor its agent is open any more: the click
  /// brings the app forward and says so, never nothing (21 Nov).
  var gone: AppAlert {
    AppAlert(
      title: isApproval ? "That approval has gone" : "That request has gone",
      message: "The agent that asked is no longer open in FXMacroscope, so there is nothing to answer.")
  }
}

/// What an approval's notification is made of, apart from the system: its categories and
/// actions (names, titles and order as the phone's: fx-macroharness's `approval` and
/// `approval-timed`), what it carries, and what is said when an answer can't be sent.
enum ApprovalNotification {
  static let category = "approval"
  /// An approval that offers MICA's five-minute pass (no read pass, not `chrome-*`).
  static let timedCategory = "approval-timed"
  static let approveAction = "approve"
  static let fiveMinutesAction = "five-minutes"
  static let denyAction = "deny"
  /// A question, or any ask with no buttons: dismissing it still tells the harness.
  static let questionCategory = "question"
  /// Macromail's notifications: a held message's, a microspace's mail.
  static let macromailCategory = "macromail"
  /// The ask a held message's dismissal names, on the mover's session.
  static let heldAsk = "held"
  /// A held message's notification carries its id under this key.
  static let heldKey = "held"
  /// An alert's notification carries its audit entry's `seq` under this key.
  static let alertKey = "alert"
  /// An MCP server's sign-in banner: its category, its Sign In action, and the key its
  /// `userInfo` carries the server's URL under.
  static let mcpCategory = "mcp-sign-in"
  static let mcpSignInAction = "mcp-sign-in"
  static let mcpKey = "mcp"
  /// A question's notification says so under this key (its ask is under `askKey`, as an
  /// approval's is), so its click isn't taken for an approval's.
  static let questionKey = "question"
  /// `userInfo`'s keys: the session (also every notification's click target), the ask, and
  /// the agent's conversation (as the phone's push names it).
  static let sessionKey = "instance"
  static let askKey = "ask"
  static let conversationKey = "conversation"
  static let microspaceKey = "microspace"

  /// Approve and Approve for 5 Minutes need the Mac unlocked; Deny works from the lock
  /// screen; none brings the app forward (no `.foreground`), as on the phone. Every
  /// category reports its dismissal (`.customDismissAction`), so a notification closed
  /// here is cleared on every client. The `cold-resume` and `yes-no-cancel` categories
  /// carry scki's actions, as the phone's do: the ones that answer `cancel` work from the
  /// lock screen, the rest need the Mac unlocked.
  private static func choiceCategory(_ name: String) -> UNNotificationCategory {
    let actions = HarnessPushAction.actions(forCategory: name).map { action in
      UNNotificationAction(
        identifier: action.rawValue, title: action.title,
        options: action.choiceID == ApprovalChoices.cancel ? [] : [.authenticationRequired])
    }
    return UNNotificationCategory(
      identifier: name, actions: actions, intentIdentifiers: [],
      options: [.customDismissAction])
  }

  /// Every category the app registers.
  static var categories: Set<UNNotificationCategory> {
    let approve = UNNotificationAction(
      identifier: approveAction, title: "Approve", options: [.authenticationRequired])
    let fiveMinutes = UNNotificationAction(
      identifier: fiveMinutesAction, title: "Approve for 5 Minutes", options: [.authenticationRequired])
    let deny = UNNotificationAction(identifier: denyAction, title: "Deny", options: [])
    return [
      choiceCategory(HarnessPushAction.coldResumeCategory),
      choiceCategory(HarnessPushAction.yesNoCancelCategory),
      UNNotificationCategory(
        identifier: category, actions: [approve, deny], intentIdentifiers: [],
        options: [.customDismissAction]),
      UNNotificationCategory(
        identifier: timedCategory, actions: [approve, fiveMinutes, deny], intentIdentifiers: [],
        options: [.customDismissAction]),
      UNNotificationCategory(
        identifier: questionCategory, actions: [], intentIdentifiers: [],
        options: [.customDismissAction]),
      UNNotificationCategory(
        identifier: macromailCategory, actions: [], intentIdentifiers: [],
        options: [.customDismissAction]),
      UNNotificationCategory(
        identifier: mcpCategory,
        actions: [
          UNNotificationAction(
            identifier: mcpSignInAction, title: "Sign In", options: [.authenticationRequired])
        ],
        intentIdentifiers: [], options: [.customDismissAction]),
    ]
  }

  /// What a dismissed notification stands for: a session's ask, or a held message.
  enum Dismissal: Equatable, Sendable {
    case ask(session: Session.ID, ask: String)
    case held(String)
  }

  /// The dismissal a notification's `userInfo` stands for; nil for one that names no ask
  /// and no held message (a microspace's mail, an ask with no id).
  static func dismissal(in userInfo: [String: String]) -> Dismissal? {
    if let target = target(in: userInfo) { return .ask(session: target.session, ask: target.ask) }
    if let held = userInfo[heldKey], !held.isEmpty { return .held(held) }
    return nil
  }

  /// The category for an approval: `approval-timed` when it offers the five minutes.
  static func category(fiveMinutes: Bool) -> String {
    fiveMinutes ? timedCategory : category
  }

  /// What a session's notification carries: the session it is about, the ask it answers
  /// (an approval's) and the agent's conversation, each where there is one.
  static func userInfo(
    session: Session.ID, ask: String? = nil, question: Bool = false, conversation: String? = nil,
    microspace: MicroSpace.ID? = nil
  ) -> [String: String] {
    var info = [sessionKey: session.uuidString]
    if let ask, !ask.isEmpty {
      info[askKey] = ask
      if question { info[questionKey] = "1" }
    }
    // The microspace only says where the conversation is: never without one.
    if let conversation, !conversation.isEmpty {
      info[conversationKey] = conversation
      if let microspace, !microspace.isEmpty { info[microspaceKey] = microspace }
    }
    return info
  }

  /// The click a session's notification stands for; nil for one that names no session (a
  /// held message's, a microspace's mail).
  static func click(in userInfo: [String: String]) -> AttentionClick? {
    guard let session = userInfo[sessionKey].flatMap(UUID.init(uuidString:)) else { return nil }
    let conversation = userInfo[conversationKey].flatMap { $0.isEmpty ? nil : $0 }
    let microspace = userInfo[microspaceKey].flatMap { $0.isEmpty ? nil : $0 }
    return AttentionClick(
      session: session, conversation: conversation,
      microspace: conversation == nil ? nil : microspace,
      isApproval: userInfo[askKey]?.isEmpty == false && userInfo[questionKey] == nil)
  }

  /// The answer an action stands for; nil for a click or any other action.
  static func decision(forAction action: String) -> ApprovalVerdict? {
    switch action {
    case approveAction: .approve
    case fiveMinutesAction: .approveForFiveMinutes
    case denyAction: .deny
    default: HarnessPushAction(rawValue: action)?.choiceID.map(ApprovalVerdict.choice)
    }
  }

  /// The session and the ask a notification's `userInfo` names; nil for one with no ask.
  static func target(in userInfo: [String: String]) -> (session: Session.ID, ask: String)? {
    guard let raw = userInfo[sessionKey], let session = UUID(uuidString: raw),
      let ask = userInfo[askKey], !ask.isEmpty
    else { return nil }
    return (session, ask)
  }

  /// The quiet notification for an answer that wasn't sent: why, then the ask's own words.
  static func notAnswered(
    verdict: ApprovalVerdict, why: String, alert: String
  ) -> (title: String, body: String) {
    let title =
      verdict.isChoice ? "Not answered" : verdict.approves ? "Not approved" : "Not denied"
    return (title, alert.isEmpty ? why : "\(why)\n\(alert)")
  }

  /// The quiet notification's identifier, apart from the ask's own.
  static func notAnsweredIdentifier(for notification: String) -> String {
    "not-answered-\(notification)"
  }
}

/// The real notifier: `UNUserNotificationCenter` and the Dock tile. Permission is requested
/// on first use, so a fresh install asks the first time something is waiting.
@MainActor
final class SystemAttentionNotifier: NSObject, AttentionNotifier {
  var onActivate: ((AttentionClick) -> Void)?
  var onActivateHeld: ((String) -> Void)?
  var onActivateMail: ((MicroSpace.ID) -> Void)?
  var onActivateAlert: ((Int) -> Void)?
  var onMcpSignIn: ((String) -> Void)?
  var onActivateMcp: ((String) -> Void)?
  var onDecide: ApprovalDecide?
  var onDismiss: ((Session.ID, String) -> Void)?
  var onDismissHeld: ((String) -> Void)?
  var onNotAnswered: ((Session.ID, String, String, String) -> Void)?
  var isAppActive: Bool { NSApp.isActive }
  /// The answers from notifications still waiting on the harness, by notification.
  private var waits: [String: ApprovalAnswerWait] = [:]

  private var center: UNUserNotificationCenter { .current() }
  /// Identifiers with a delivered notification. `AppModel` calls `withdraw` for every
  /// unflagged session on every sync, so this keeps the common no-op case free of XPC.
  private var posted: Set<String> = []

  /// A held message's notification identifier: apart from any session's UUID.
  private static func heldIdentifier(_ messageID: String) -> String { "macromail:\(messageID)" }
  /// A microspace's mail notification identifier: apart from its sessions' asks, so an
  /// ask settling never withdraws it.
  private static func mailIdentifier(_ id: MicroSpace.ID) -> String { "mail:\(id)" }
  /// An MCP server's sign-in banner's identifier.
  private static func mcpIdentifier(_ key: String) -> String { "mcp:\(key)" }

  private override init() {
    super.init()
    center.delegate = self
    center.setNotificationCategories(ApprovalNotification.categories)
  }

  /// Nil outside an `.app` bundle (`swift run`, the debugger, tests), where
  /// `UNUserNotificationCenter.current()` crashes.
  static func makeIfAvailable(bundle: Bundle = .main) -> SystemAttentionNotifier? {
    bundle.bundleURL.pathExtension == "app" ? SystemAttentionNotifier() : nil
  }

  func notify(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String?,
    title: String, body: String
  ) {
    deliver(
      Pending(
        identifier: id.uuidString, title: title, body: body,
        userInfo: ApprovalNotification.userInfo(
          session: id, ask: ask, question: true, conversation: conversation,
          microspace: microspace),
        category: ApprovalNotification.questionCategory))
  }

  func notifyApproval(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String,
    fiveMinutes: Bool, choiceCategory: String?, title: String, body: String
  ) {
    deliver(
      Pending(
        identifier: id.uuidString, title: title, body: body,
        userInfo: ApprovalNotification.userInfo(
          session: id, ask: ask, conversation: conversation, microspace: microspace),
        category: choiceCategory ?? ApprovalNotification.category(fiveMinutes: fiveMinutes)))
  }

  func notifyHeld(_ messageID: String, title: String, body: String) {
    deliver(
      Pending(
        identifier: Self.heldIdentifier(messageID), title: title, body: body,
        userInfo: [ApprovalNotification.heldKey: messageID],
        category: ApprovalNotification.macromailCategory))
  }

  func withdrawHeld(_ messageID: String) {
    remove(Self.heldIdentifier(messageID))
  }

  func notifyMail(_ microspaceID: MicroSpace.ID, title: String, body: String) {
    deliver(
      Pending(
        identifier: Self.mailIdentifier(microspaceID), title: title, body: body,
        userInfo: ["mail": microspaceID], category: ApprovalNotification.macromailCategory))
  }

  func withdrawMail(_ microspaceID: MicroSpace.ID) {
    remove(Self.mailIdentifier(microspaceID))
  }

  func notifyAlert(seq: Int, title: String, body: String) {
    deliver(
      Pending(
        identifier: "alert:\(seq)", title: title, body: body,
        userInfo: [ApprovalNotification.alertKey: String(seq)]))
  }

  func notifyAccountReset(key: String, title: String, body: String) {
    deliver(Pending(identifier: "account-reset:\(key)", title: title, body: body, userInfo: [:]))
  }

  func notifyMcpSignIn(key: String, title: String, body: String) {
    deliver(
      Pending(
        identifier: Self.mcpIdentifier(key), title: title, body: body,
        userInfo: [ApprovalNotification.mcpKey: key], category: ApprovalNotification.mcpCategory))
  }

  func withdrawMcpSignIn(key: String) {
    remove(Self.mcpIdentifier(key))
  }

  /// One notification on its way to the system.
  private struct Pending: Sendable {
    let identifier: String
    let title: String
    let body: String
    let userInfo: [String: String]
    /// The actions' category; nil for a plain notification.
    var category: String?
  }

  private func deliver(_ pending: Pending) {
    // THE AUTHORIZATION RACE (19 Oct, the human's "MACS itself is cancelling the
    // notifications"): the add used to fire while requestAuthorization was still in
    // flight — on a FRESH grant (after a reset, first ask) the banner was posted before
    // permission existed and the system retracted it 128 ms later. Post only once the
    // settings say authorized, and log the whole path at notice: the success side was
    // trace, which the unified log drops — three silent tests went undiagnosable.
    center.getNotificationSettings { settings in
      let status = settings.authorizationStatus
      Task { @MainActor in
        self.handleAuthorization(status, pending)
      }
    }
  }

  func withdraw(_ id: Session.ID) {
    remove(id.uuidString)
  }

  /// An answer chosen on a notification: asked of `onDecide`. Sent: the notification goes,
  /// and the harness's answer is waited on (`ApprovalAnswerWait`). Not sent, refused later,
  /// or not answered in time: a quiet one says why (as the phone's does).
  private func answer(
    _ verdict: ApprovalVerdict, session: Session.ID, ask: String, notification: String, alert: String
  ) {
    let notAnswered: @MainActor (String) -> Void = { [weak self] why in
      self?.waits[notification] = nil
      self?.postNotAnswered(
        verdict, why: why, session: session, ask: ask, notification: notification, alert: alert)
    }
    let wait = ApprovalAnswerWait(ask: ask, notAnswered: notAnswered)
    let outcome =
      onDecide?(session, ask, verdict) { [weak self, weak wait] outcome in
        wait?.answered(outcome)
        self?.waits[notification] = nil
      } ?? .notAnswered("FXMacroscope couldn't find that agent.")
    switch outcome {
    case .sent:
      // Whether or not this run posted it: one from before a relaunch goes too.
      posted.remove(notification)
      center.removeDeliveredNotifications(withIdentifiers: [notification])
      // Unless the harness already answered (a refusal before it was sent, say).
      if !wait.isSettled { waits[notification] = wait }
    case .notAnswered(let why):
      wait.cancel()
      postNotAnswered(
        verdict, why: why, session: session, ask: ask, notification: notification, alert: alert)
    }
  }

  /// The quiet "couldn't answer" note, reported to the audit log.
  private func postNotAnswered(
    _ verdict: ApprovalVerdict, why: String, session: Session.ID, ask: String,
    notification: String, alert: String
  ) {
    let said = ApprovalNotification.notAnswered(verdict: verdict, why: why, alert: alert)
    let content = UNMutableNotificationContent()
    content.title = said.title
    content.body = said.body
    content.threadIdentifier = session.uuidString
    content.interruptionLevel = .passive
    let request = UNNotificationRequest(
      identifier: ApprovalNotification.notAnsweredIdentifier(for: notification),
      content: content, trigger: nil)
    center.add(request) { error in
      if let error {
        log.warning("not-answered note: add FAILED \(error.localizedDescription)")
      }
    }
    onNotAnswered?(session, ask, said.title, said.body)
  }

  private func remove(_ identifier: String) {
    guard posted.remove(identifier) != nil else { return }
    center.removeDeliveredNotifications(withIdentifiers: [identifier])
  }

  func setBadge(count: Int) {
    NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
  }

  private func handleAuthorization(_ status: UNAuthorizationStatus, _ pending: Pending) {
    let id = pending.identifier
    switch status {
    case .notDetermined:
      center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
        let described = error.map(String.init(describing:)) ?? "-"
        log.info("requestAuthorization granted \(granted) \(described)")
        Task { @MainActor in
          if granted {
            self.post(pending)
          } else {
            log.warning("notify \(id): NOT authorized, dropped")
          }
        }
      }
    case .authorized, .provisional, .ephemeral:
      post(pending)
    case .denied:
      log.warning("notify \(id): notifications denied in Settings, dropped")
    @unknown default:
      log.warning("notify \(id): unknown auth status, attempting post")
      post(pending)
    }
  }

  private func post(_ pending: Pending) {
    let id = pending.identifier
    let content = UNMutableNotificationContent()
    content.title = pending.title
    content.body = pending.body
    content.sound = .default
    content.userInfo = pending.userInfo
    if let category = pending.category { content.categoryIdentifier = category }
    posted.insert(id)
    // Same identifier per session (or held message), so a newer wait replaces the older.
    let title = pending.title
    center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) {
      error in
      if let error {
        log.warning("notify \(id): add FAILED \(error.localizedDescription)")
      } else {
        log.info(AttentionLogLine.accepted(id, title: title))
      }
    }
  }
}

extension SystemAttentionNotifier: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let content = response.notification.request.content
    let userInfo = content.userInfo
    var strings: [String: String] = [:]
    for (key, value) in userInfo {
      if let key = key as? String, let value = value as? String { strings[key] = value }
    }
    // Dismissed (closed, not clicked): the harness hears the ask was seen, in the
    // background; a notification that names no ask does nothing.
    if response.actionIdentifier == UNNotificationDismissActionIdentifier {
      let notification = response.notification.request.identifier
      let dismissal = ApprovalNotification.dismissal(in: strings)
      Task { @MainActor in
        self.posted.remove(notification)
        switch dismissal {
        case .ask(let session, let ask): self.onDismiss?(session, ask)
        case .held(let id): self.onDismissHeld?(id)
        case nil: break
        }
      }
      completionHandler()
      return
    }
    // Sign In on an MCP server's banner: the sign-in opens the browser, so the app stays
    // where it is.
    if response.actionIdentifier == ApprovalNotification.mcpSignInAction {
      let notification = response.notification.request.identifier
      if let key = strings[ApprovalNotification.mcpKey] {
        Task { @MainActor in
          self.posted.remove(notification)
          self.onMcpSignIn?(key)
        }
      }
      completionHandler()
      return
    }
    // Approve, Approve for 5 Minutes, Deny or a gate's choice: answered here, in the background, without
    // activating the app.
    if let verdict = ApprovalNotification.decision(forAction: response.actionIdentifier) {
      let notification = response.notification.request.identifier
      let alert = content.body
      // The answer is logged as `banner action` where it is answered, with its ask and agent.
      if let target = ApprovalNotification.target(in: strings) {
        Task { @MainActor in
          self.answer(
            verdict, session: target.session, ask: target.ask,
            notification: notification, alert: alert)
        }
      } else {
        log.info("banner action \(response.actionIdentifier): no ask in request \(notification)")
      }
      completionHandler()
      return
    }
    let click = ApprovalNotification.click(in: strings)
    let held = strings["held"]
    let mail = strings["mail"]
    let alert = strings[ApprovalNotification.alertKey].flatMap { Int($0) }
    let mcp = strings[ApprovalNotification.mcpKey]
    log.info(
      "notification click: id \(click?.session.uuidString ?? "nil"), request identifier \(response.notification.request.identifier)"
    )
    // The userInfo carries the alert's words: contents, so debug alone (logging design).
    log.debug("notification click userInfo \(String(describing: response.notification.request.content.userInfo))")
    Task { @MainActor in
      NSApp.activate()
      if let click { self.onActivate?(click) }
      if let held { self.onActivateHeld?(held) }
      if let mail { self.onActivateMail?(mail) }
      if let alert { self.onActivateAlert?(alert) }
      if let mcp { self.onActivateMcp?(mcp) }
    }
    completionHandler()
  }

  /// Shown even while the app is frontmost: the waiting session may still be off screen.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
  }
}
