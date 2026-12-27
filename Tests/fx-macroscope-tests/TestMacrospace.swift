import Foundation
import MacsSharedCore

@testable import fx_macroscope
import MacsModel

extension MacroSpaceFolder {
  /// A macrospace at `root` that tests walk by hand: nothing is read from disk.
  static func test(_ root: String) -> MacroSpaceFolder {
    MacroSpaceFolder(
      root: URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL,
      config: Config(exclude: Config.defaultExclude))
  }
}

@MainActor
extension AppModel {
  /// Opens `root` as the window's macrospace with `microspaces` (paths) as its walk and
  /// `conversations` (per microspace path) as what's on disk, and `collapsed`, `filter` and
  /// `showsHiddenFiles` as its `config.local.toml`; nothing touches the disk (the sidebar
  /// state's writes land in `collapsedWrites`). `settings` nil: settings of its own.
  func openTestMacrospace(
    _ root: String, microspaces: [String], conversations: [String: [Conversation]] = [:],
    collapsed: Set<String> = [], filter: AgentFilter = .allFiles, showsHiddenFiles: Bool = false,
    listRoot: String = MacroSpaceTree.rootKey, collapsedWrites: CollapsedWrites? = nil,
    settings: MacroSpaceSettings? = nil
  ) {
    readSidebarState = { _ in
      .init(
        collapsed: collapsed, agentFilter: filter, showsHiddenFiles: showsHiddenFiles,
        root: listRoot)
    }
    // Settings of its own: what is open inside a microspace is saved by path (macs-7), and
    // the tests' paths repeat.
    self.settings =
      settings ?? MacroSpaceSettings(defaults: UserDefaults(suiteName: "test-ms-\(UUID())")!)
    writeSidebarState = { _, state in
      collapsedWrites?.sets.append(state.collapsed)
      collapsedWrites?.states.append(state)
    }
    walk = { _ in microspaces.map { URL(fileURLWithPath: $0) } }
    listConversations = {
      ConversationIndex.ordered(conversations[$0.standardizedFileURL.path] ?? [])
    }
    readLock = { _ in .free }
    // The harness's tree, built from the store as maha would (macs-12).
    navTreeSource = { FakeNavTree.tree(of: $0) }
    open(macrospace: .test(root))
  }
}

/// What a test macrospace's sidebar saved, in order.
final class CollapsedWrites {
  /// Each write's collapsed set.
  var sets: [Set<String>] = []
  /// Each write in full.
  var states: [MacroSpaceFolder.SidebarState] = []
}
