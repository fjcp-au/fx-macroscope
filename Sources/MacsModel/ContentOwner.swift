import Foundation

/// Whose content area is shown (050702 macs-6; 053951): the selected row's `ItemKey`, or
/// nil when the area shows nothing. Pure: the app maps its selection to a `Selection`.
package enum ContentOwner {
  /// What is selected, as far as the content area cares.
  package enum Selection: Equatable, Sendable {
    /// No row is selected.
    case none
    /// A row with a key of its own.
    case row(ItemKey)
  }

  /// The owner of `selection`'s content area.
  /// - No row: nil, so nothing shows: no conversation, no column, no placeholder.
  /// - The macrospace's own row: nil as well; its saved slots stay saved, and are not shown.
  /// - Any other row: its own key, so it never shows the last item's layout.
  package static func owner(of selection: Selection) -> ItemKey? {
    switch selection {
    case .none, .row(.macrospace): nil
    case .row(let key): key
    }
  }

  /// The owner a layout may be stored under: `owner(of:)`, and only a row that can hold
  /// content. A folder or a reminder shows nothing, so nothing is stored for it.
  package static func contentOwner(of selection: Selection) -> ItemKey? {
    guard let owner = owner(of: selection), hasContent(owner) else { return nil }
    return owner
  }

  /// Whether `item` can hold content of its own (a conversation, a file, a shell); every
  /// other row owns an empty layout until it is given a tree.
  package static func hasContent(_ item: ItemKey) -> Bool {
    switch item {
    case .agent, .newAgent, .freshAgent, .viewer, .shell, .macromail, .audit, .pacer, .providers:
      true
    case .macrospace, .microspace, .location, .mcpServers, .resuming, .orphan, .folder,
      .reminder, .servicesGroup, .process, .mailNotMoved, .favourite, .favouritesHeading:
      false
    }
  }
}
