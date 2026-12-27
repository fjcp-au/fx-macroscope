import AppKit
import MacsModel

/// Where File › Open… opens a chosen file: a viewer or an editor (the human, 22 Nov, backlog
/// `20261122050650`). The panel's popup remembers the last choice.
enum OpenInChoice: String, CaseIterable {
  case viewer, editor

  var title: String {
    switch self {
    case .viewer: "Viewer"
    case .editor: "Editor"
    }
  }

  static let defaultsKey = "openPanel.openIn"

  /// The last choice made in the panel; a viewer until one is.
  static var remembered: OpenInChoice {
    get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .viewer }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
  }
}

/// The Open panel's "Open in: Viewer / Editor" popup, as TextEdit's and Preview's
/// accessories are; enabled only while a file is among the chosen, since a folder opens
/// as a folder whatever it says. A viewer only, greyed, when the window's harness starts
/// no editors (and an editor only when it starts no viewers).
@MainActor
final class OpenInAccessory: NSObject, NSOpenSavePanelDelegate {
  let view: NSView
  private let popup: NSPopUpButton
  private let offered: [OpenInChoice]

  init(model: AppModel) {
    offered = OpenInChoice.allCases.filter {
      $0 == .viewer ? model.offersViewers : model.offersEditors
    }
    popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.addItems(withTitles: offered.map(\.title))
    let remembered = OpenInChoice.remembered
    popup.selectItem(at: offered.firstIndex(of: remembered) ?? 0)
    popup.isEnabled = false
    let label = NSTextField(labelWithString: Self.label)
    let stack = NSStackView(views: [label, popup])
    stack.orientation = .horizontal
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
    stack.translatesAutoresizingMaskIntoConstraints = true
    stack.setFrameSize(stack.fittingSize)
    view = stack
    super.init()
  }

  static let label = "Open in:"

  /// The popup's choice.
  var choice: OpenInChoice {
    offered.indices.contains(popup.indexOfSelectedItem)
      ? offered[popup.indexOfSelectedItem] : .viewer
  }

  func panelSelectionDidChange(_ sender: Any?) {
    guard let panel = sender as? NSOpenPanel else { return }
    setFileChosen(panel.urls.contains { !Self.isFolder($0) })
  }

  /// The popup is live only while a file is chosen, and there's a choice to make.
  func setFileChosen(_ fileChosen: Bool) {
    popup.isEnabled = fileChosen && offered.count > 1
  }

  nonisolated static func isFolder(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }
}

extension AppModel {
  /// A file the Open panel chose, in a viewer or an editor of this window as `choice`
  /// says, else the other kind; false when neither can open it here (it means its folder).
  func open(_ file: URL, in choice: OpenInChoice) -> Bool {
    switch choice {
    case .viewer: openViewer(of: file) || openEditor(of: file)
    case .editor: openEditor(of: file) || openViewer(of: file)
    }
  }
}
