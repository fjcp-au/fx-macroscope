import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The tree from maha alone, step 1 (fx-agents-arch's `2026-12-04-tree-on-expand-design.md`,
/// macs-11): the app's own rows keep maha's order.
@MainActor
struct NavTreeNodeOrderTests {
  @Test func shellsAndRemindersFollowTheirNodesOrder() {
    let owner = UUID()
    func shellRow(_ name: String) -> AppModel.SidebarItem {
      let place = ShellPlace(owner: owner, name: name)
      return .init(kind: .shell(place), depth: 3, id: place)
    }
    let reminder = AppModel.ReminderPlace(owner: owner, stamp: "st", id: "r1")
    let rows = [
      shellRow("b"), shellRow("a"), shellRow("unnamed"),
      AppModel.SidebarItem(kind: .reminder(reminder), depth: 3, id: reminder.key),
    ]
    let order = [
      NavNode(key: "shell:c|x/a", kind: .shell, label: "a", shell: "a"),
      NavNode(key: "reminder:c|r1", kind: .reminder, label: "Backup", id: "r1"),
      NavNode(key: "shell:c|x/b", kind: .shell, label: "b", shell: "b"),
    ]
    let names = AppModel.inNodeOrder(rows, order).map { row -> String in
      switch row.kind {
      case .shell(let place): place.name
      case .reminder(let place): place.id
      default: "?"
      }
    }
    #expect(names == ["a", "r1", "b", "unnamed"])
    #expect(AppModel.inNodeOrder(rows, []).count == rows.count, "no nodes: as they came")
  }
}
