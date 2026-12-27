import MacsModel
import SwiftUI

/// A row's plan (`AppModel.rowMenuPlan`) as a SwiftUI right-click menu draws it: its groups,
/// a divider between two (macs-23, the Favourites column).
///
/// - **Made as the menu is drawn:** `plan` is a closure, so the plan (and Open With ▸'s
///   question to the Mac) is asked only when the menu opens, never at each redraw of the row.
/// - **The items:** Open With ▸ and Attach Agent ▸ as submenus, a tick with its mark, a
///   greyed entry with its reason, each with its symbol (`PlanEntryLabel`), as
///   `RowMenuBuilder` draws them in AppKit.
/// - **`LinkPlanItems`** (a link's menu in a document) draws a plan the same way; the two
///   may become one when the link menus are next changed.
struct PlanMenuItems: View {
  let plan: () -> [[RowMenuEntry]]
  /// Runs an item (`AppModel.perform`).
  let perform: (RowMenuEntry) -> Void
  /// Attaches the file to the chosen agent (Attach Agent ▸).
  let adopt: (URL, Session.ID) -> Void

  var body: some View {
    let plan = plan()
    ForEach(Array(plan.enumerated()), id: \.offset) { index, group in
      if index > 0 { Divider() }
      ForEach(group, id: \.command) { entry in item(entry) }
    }
  }

  @ViewBuilder private func item(_ entry: RowMenuEntry) -> some View {
    if case .submenu(let groups) = entry.run {
      Menu {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
          if index > 0 { Divider() }
          ForEach(Array(group.enumerated()), id: \.offset) { _, sub in AnyView(item(sub)) }
        }
      } label: {
        PlanEntryLabel(entry: entry)
      }
    } else if case .adopt(let file, let choices) = entry.run {
      Menu {
        ForEach(choices, id: \.session) { choice in
          Button(choice.title) { adopt(file, choice.session) }
        }
      } label: {
        PlanEntryLabel(entry: entry)
      }
    } else if entry.state == .on {
      Toggle(isOn: Binding(get: { true }, set: { _ in perform(entry) })) { PlanEntryLabel(entry: entry) }
        .disabled(entry.disabledReason != nil).help(entry.disabledReason ?? "")
    } else {
      Button { perform(entry) } label: { PlanEntryLabel(entry: entry) }
        .disabled(entry.disabledReason != nil).help(entry.disabledReason ?? "")
    }
  }
}

/// A plan entry's title, with its symbol (062014, `MenuSymbols`) when it has one.
struct PlanEntryLabel: View {
  let entry: RowMenuEntry

  var body: some View {
    if let symbol = MenuSymbols.symbol(for: entry) {
      Label(entry.title, systemImage: symbol)
    } else {
      Text(entry.title)
    }
  }
}
