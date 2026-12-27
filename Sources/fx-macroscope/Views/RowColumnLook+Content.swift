import AppKit
import MacsModel
import SwiftUI

// How a row column names, marks and heads what it shows, read from its `ColumnContent`
// (153923: moved here from `ColumnStripLook` with the strip's views gone; that keeps only
// the layout the drops and the shared widths use).

extension RowColumnLook {
  /// A column's name, as its row shows it.
  @MainActor static func title(of content: ColumnContent) -> String {
    switch content {
    case .agent(let session, _): SessionRowPresentation(session).title
    case .fileAgent(let session, _, _): AttachedFile.agentName(of: session)
    case .file(let viewer): viewer.name
    case .opening(let path): (path as NSString).lastPathComponent
    case .freshAgent: "New Agent"
    case .gone: "Gone"
    }
  }

  /// Where a fresh agent's placeholder says it starts: its folder's name, or its
  /// microspace's for the root.
  @MainActor static func freshAgentFolder(_ folder: String, in microspace: MicroSpace?) -> String {
    folder.isEmpty ? microspace?.name ?? "its microspace" : (folder as NSString).lastPathComponent
  }

  /// Whether the column draws a header over `content` (044915): only where the content
  /// shows none that takes the column's chrome. An agent not running, a file opening, a
  /// fresh agent and gone have none. A running agent's header is gone in Tabs (`tabs`, its
  /// tab bar instead) and under a shell in its main column (`covered`). An attached agent's
  /// has none in Tabs; under a shell its file's header takes the chrome
  /// (`FileSessionPaneView`). A file's always shows.
  @MainActor static func ownsHeader(_ content: ColumnContent, tabs: Bool = false, covered: Bool = false) -> Bool {
    switch content {
    case .agent(_, _?): tabs || covered
    case .fileAgent: tabs
    case .file: false
    case .agent(_, nil), .opening, .freshAgent, .gone: true
    }
  }

  /// As `ownsHeader(_:tabs:covered:)`, read from the agent's `panels` (nil for no agent).
  @MainActor static func ownsHeader(_ content: ColumnContent, panels: AgentPanels?) -> Bool {
    ownsHeader(content, tabs: panels?.arrangement == .tabs, covered: panels?.mainShell != nil)
  }

  /// A column's icon, as its row's.
  @MainActor static func symbol(of content: ColumnContent) -> String {
    switch content {
    case .agent, .fileAgent: SidebarSymbols.agent
    case .file(let viewer): FileTabBar.symbol(of: viewer)
    case .opening: "doc"
    case .freshAgent: SidebarSymbols.agent
    case .gone: "questionmark.square.dashed"
    }
  }
}
