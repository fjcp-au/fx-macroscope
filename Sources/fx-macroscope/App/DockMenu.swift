import AppKit
import MacsModel
import MacsSharedCore

/// A conversation the Dock icon's menu offers: one of any window's microspaces' agent
/// conversations, live or on disk.
struct RecentConversation {
  let model: AppModel
  let session: Session.ID
  let title: String
  let microspaceTitle: String
  /// When it was last active: its last output while it runs here, else its last write on disk.
  let date: Date
}

extension WindowManager {
  /// How many conversations the Dock menu lists (the human, 19 Nov).
  static let recentConversationLimit = 5

  /// The most recently active agent conversations across every window's microspaces,
  /// newest first: running ones and inactive ones on disk alike, shells never. Each
  /// macrospace once, however many windows it has (macs-21).
  func recentConversations(limit: Int = WindowManager.recentConversationLimit)
    -> [RecentConversation]
  {
    var all: [RecentConversation] = []
    for model in models {
      for microspace in model.store.microspaces {
        for session in model.store.sessions(in: microspace.id) where session.kind == .microAgent {
          all.append(
            RecentConversation(
              model: model, session: session.id, title: session.title,
              microspaceTitle: microspace.title, date: model.store.shownLastActivity(of: session)))
        }
      }
    }
    // The title breaks a tie, so the order never shuffles between two openings of the menu.
    all.sort { ($0.date, $1.title) > ($1.date, $0.title) }
    return Array(all.prefix(limit))
  }

  /// The Dock menu's New Scratch Conversation: as File's, in the scratch macrospace's
  /// window, which comes forward.
  func newScratchConversationFromDock() {
    guard canMakeScratch else { return }
    newScratchConversation()
    NSApp?.activate()
  }

  /// The Dock menu's New Scratch Note (macs-6): as File's, in the scratch macrospace's
  /// window, which comes forward.
  func newScratchNoteFromDock() {
    guard canMakeScratch else { return }
    newScratchNote()
    NSApp?.activate()
  }

  /// A Dock menu conversation: its window forward, its row selected, and started when it
  /// is inactive (MICA resumes it by name). A start another app's hold refuses has said
  /// so in an alert; the row is still selected.
  func openRecent(_ recent: RecentConversation) {
    let model = recent.model
    model.bringForward()
    let inactive = model.store.session(recent.session)?.state == .inactive
    let started = inactive && model.startConversation(recent.session)
    if !started { model.select(recent.session) }
    NSApp?.activate()
  }
}

/// The Dock icon's right-click menu (the human, 19 Nov): New Scratch Agent and New Scratch Note
/// (macs-6), then the last
/// five conversations across microspaces, most recent first, each opening its conversation.
/// App-lifetime, like the menu bar's owners; AppKit asks for the menu each time it's shown.
@MainActor
final class DockMenuOwner: NSObject {
  static let scratchTitle = "New Scratch Agent"
  static let scratchNoteTitle = FileMenuOwner.newScratchNoteTitle
  static let recentHeader = "Recent Agents"

  private weak var manager: WindowManager?
  /// The conversations the menu last built, by item tag.
  private var recents: [RecentConversation] = []

  init(manager: WindowManager) {
    self.manager = manager
    super.init()
  }

  func menu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let scratch = NSMenuItem(
      title: Self.scratchTitle, action: #selector(newScratchConversation), keyEquivalent: "")
    scratch.target = self
    scratch.isEnabled = manager?.canMakeScratch == true
    menu.addItem(scratch)
    let note = NSMenuItem(
      title: Self.scratchNoteTitle, action: #selector(newScratchNote), keyEquivalent: "")
    note.target = self
    note.isEnabled = manager?.canMakeScratch == true
    menu.addItem(note)
    recents = manager?.recentConversations() ?? []
    guard !recents.isEmpty else { return menu }
    menu.addItem(.separator())
    menu.addItem(NSMenuItem.sectionHeader(title: Self.recentHeader))
    for (index, recent) in recents.enumerated() {
      let item = NSMenuItem(
        title: WindowColorLook.dockTitle(recent.title, color: recent.model.windowColor),
        action: #selector(openRecent(_:)), keyEquivalent: "")
      item.target = self
      item.tag = index
      item.subtitle = recent.microspaceTitle
      menu.addItem(item)
    }
    return menu
  }

  @objc private func newScratchConversation() { manager?.newScratchConversationFromDock() }
  @objc private func newScratchNote() { manager?.newScratchNoteFromDock() }

  @objc private func openRecent(_ item: NSMenuItem) {
    guard recents.indices.contains(item.tag) else { return }
    manager?.openRecent(recents[item.tag])
  }
}
