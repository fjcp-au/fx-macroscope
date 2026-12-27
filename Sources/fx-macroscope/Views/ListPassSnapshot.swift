import Foundation

/// What the sidebar's pass watches or reads, as it was at one pass (175721). Observation's
/// `onChange` doesn't say which value started a pass, so the next pass compares its snapshot with
/// the last one's and names what differs: that shows which value starts passes with no visible
/// change, for the item that calms the sidebar.
struct ListPassSnapshot: Equatable {
  var sidebarRevision = 0
  var idleTick = 0
  var selection: AnyHashable?
  /// The sessions with mail marked, with reminders, and with a running shell.
  var mailMarks: Set<UUID> = []
  var reminders: Set<UUID> = []
  var runningShells: Set<UUID> = []

  /// The names of the values that differ from `last`, in a fixed order; empty when none does.
  func changes(from last: ListPassSnapshot) -> [String] {
    var names: [String] = []
    if sidebarRevision != last.sidebarRevision { names.append("sidebarRevision") }
    if idleTick != last.idleTick { names.append("idleTick") }
    if selection != last.selection { names.append("selection") }
    if mailMarks != last.mailMarks { names.append("mailMarks") }
    if reminders != last.reminders { names.append("reminders") }
    if runningShells != last.runningShells { names.append("runningShells") }
    return names
  }
}
