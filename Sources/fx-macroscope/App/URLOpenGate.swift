import AppKit

/// What `fx-macroscope://open` does before it changes anything (205002; fx-agents-arch's
/// `2026-12-02-security-fixes-macs-url-and-links.md`, macs-1). Any web page or app can
/// send the URL, so:
///
/// - **A folder in no window yet asks first:** nothing is opened, added or saved before Open.
/// - **A known folder asks before an agent starts:** when the open would make an agent
///   active there (`AppModel.microspaceStartingAgent`).
/// - **A known folder whose agent is active** opens, and selects it, with no question.
/// - **A missing path, or the home folder,** alerts as before.
enum URLOpenDecision: Equatable {
  case open
  case askToOpen
  case askToStart
  case alert

  static func decide(_ target: OpenRequest.Target, isKnown: Bool, startsAgent: Bool) -> Self {
    switch target {
    case .missing, .holdsHome: .alert
    case .macrospace, .loneMicroSpace, .plainFolder:
      !isKnown ? .askToOpen : startsAgent ? .askToStart : .open
    }
  }
}

/// One of the open URL's questions, as its alert asks it: Cancel is the default, so
/// Return doesn't go ahead.
struct URLOpenQuestion: Equatable {
  let title: String
  let message: String
  /// The button that goes ahead; the other is Cancel.
  let proceed: String

  /// A folder in no window yet.
  static func open(_ folder: URL) -> Self {
    URLOpenQuestion(
      title: "Open “\(folder.lastPathComponent)” in FXMacroscope?",
      message: """
        \(folder.path)

        A web page or another app asked to open it. Opening it starts an agent there, \
        under that folder's own settings.
        """,
      proceed: "Open")
  }

  /// A known microspace where the open would make an agent active.
  static func start(in microspace: URL) -> Self {
    URLOpenQuestion(
      title: "Start an agent in “\(microspace.lastPathComponent)”?",
      message: "\(microspace.path)\n\nA web page or another app asked to open it.",
      proceed: "Start")
  }

  /// Asks in an app-modal alert; true to go ahead.
  @MainActor static func askModally(_ question: Self) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = question.title
    alert.informativeText = question.message
    // Cancel first: it is the default button, so Return cancels.
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: question.proceed)
    NSApp?.activate()
    return alert.runModal() == .alertSecondButtonReturn
  }
}
