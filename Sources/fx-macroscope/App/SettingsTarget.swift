import Foundation
import MacsModel

/// What the Settings window's panes show (arch's settings design, macs-a): the selected row
/// of the macrospace window last in front.
///
/// - A row in a microspace (an agent, a file or a folder) sets that microspace.
/// - An agent's row also sets the agent.
/// - The macrospace's own row, or a folder outside every microspace, sets neither.
/// - With no macrospace window, only the User pane has content.
struct SettingsTarget: Equatable, Sendable {
  /// A macrospace or microspace: the name its pane's first line gives, and its folder.
  struct Space: Equatable, Sendable {
    /// The macrospace's name, or the microspace's mail address (its folder's name when it
    /// has none).
    var name: String
    var root: URL
  }

  /// The selected agent, and what the Agent pane's rows say of it (macs-b).
  struct Agent: Equatable, Sendable {
    var name: String
    /// `CODE/NAME`; nil when its microspace has no mail.
    var address: String?
    /// Its `<name>.agent/` folder; nil for an agent with no package.
    var package: URL?
    /// What its `meta.json` pins; all unpinned with no `meta.json` yet.
    var pins = AgentPins()
    /// Whether it never sleeps, live from its harness; nil while it isn't running.
    var staysAwake: Bool? = nil
    /// What it runs on now, in its info line's words (`claude-code (work) · Large`); nil
    /// while it isn't running, or before its harness says.
    var runningNow: String? = nil
  }

  /// A pane's target, or why it has none.
  enum Slot<Value: Equatable & Sendable>: Equatable, Sendable {
    case set(Value)
    case unset(String)

    var value: Value? {
      if case .set(let value) = self { return value }
      return nil
    }
  }

  static let noWindow = "Open a macrospace to see its settings"
  static let noMacrospaceFolder = "This window has no macrospace folder"
  static let selectInMicrospace = "Select something in a microspace"
  static let selectAgent = "Select an agent"

  var macrospace: Slot<Space>
  var microspace: Slot<Space>
  var agent: Slot<Agent>

  /// With no macrospace window: nothing but the User pane.
  static let empty = SettingsTarget(
    macrospace: .unset(noWindow), microspace: .unset(noWindow), agent: .unset(noWindow))

  /// Reads an agent's pins, given its microspace's root, its package and its conversation
  /// id; the disk in production, a stand-in in tests.
  typealias PinsReader = (_ root: URL, _ package: String?, _ conversation: String?) -> AgentPins

  /// The target `model`'s window gives: its macrospace, and its selected row's microspace
  /// and agent.
  @MainActor
  static func of(
    _ model: AppModel?,
    readPins: PinsReader = AgentPins.read(root:package:conversation:)
  ) -> SettingsTarget {
    guard let model, model.hasMacroSpace else { return .empty }
    var macrospace = Slot<Space>.unset(noMacrospaceFolder)
    if let root = model.macrospaceRootFolder {
      macrospace = .set(Space(name: model.displayName, root: root))
    }
    let item = model.selectedSidebarItem
    let session = item.flatMap { item -> Session? in
      guard case .session(let id) = item.kind else { return nil }
      return model.store.session(id)
    }
    guard let found = microspace(of: item, session: session, in: model),
      let root = found.url
    else {
      return SettingsTarget(
        macrospace: macrospace, microspace: .unset(selectInMicrospace),
        agent: .unset(selectAgent))
    }
    let code = model.readMailAddress(root)
    let space = Space(name: code ?? found.name, root: root)
    var agent = Slot<Agent>.unset(selectAgent)
    if let session, session.kind == .microAgent {
      var row = agentRow(session, code: code, root: root)
      row.pins = readPins(root, session.package, session.conversationID)
      // Live only while it runs: an inactive agent shows "—" for both. An asleep one
      // has stays-awake off (it couldn't sleep otherwise), and runs on nothing now.
      if session.state.isLive, let pane = model.agentPane(of: .session(session.id)) {
        if pane.transcript.isAsleep {
          row.staysAwake = false
        } else {
          row.staysAwake = pane.staysAwake
          row.runningNow = TranscriptStatus.trail(
            provider: pane.transcript.provider,
            account: pane.transcript.account, tier: pane.transcript.tier,
            model: pane.transcript.model)
        }
      }
      agent = .set(row)
    }
    return SettingsTarget(macrospace: macrospace, microspace: .set(space), agent: agent)
  }

  /// The microspace the row is in: an agent's, the microspace's own row, or the one
  /// holding a file or folder; nil for the macrospace's own row and anything outside.
  @MainActor
  private static func microspace(
    of item: AppModel.SidebarItem?, session: Session?, in model: AppModel
  ) -> MicroSpace? {
    guard let item else { return nil }
    switch item.kind {
    case .root: return nil
    case .session: return session.flatMap { model.store.microspace($0.microspaceID) }
    case .microspace(let id, _): return model.store.microspace(id)
    default:
      return model.newFileFolder(for: item.kind).flatMap { model.microspace(containing: $0) }
    }
  }

  /// An agent's row as the Agent pane names it: its title, and its address as Rename…
  /// gives it.
  private static func agentRow(_ session: Session, code: String?, root: URL) -> Agent {
    let short =
      session.conversationSlug ?? session.conversationShortID
      ?? session.conversationID.map(Conversation.shortID(of:))
    let address = code.flatMap { code in short.map { "\(code)/\($0)" } }
    return Agent(
      name: session.title, address: address,
      package: session.package.map { root.appendingPathComponent($0, isDirectory: true) })
  }
}
