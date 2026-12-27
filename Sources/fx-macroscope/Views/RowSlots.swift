import SwiftUI

/// The fixed slots at the right of the navigation column's rows (backlog 20261126223429,
/// The human 27 Nov: "things that are always there, so everything lines up in columns"): every
/// row that has a trailing mark draws every slot, in this order and at this width, blank
/// where it has nothing to show, so each mark keeps its column down the list.
///
/// | Slot         | Shows                                                                   |
/// | ------------ | ----------------------------------------------------------------------- |
/// | `close`      | an open file's ✕                                                        |
/// | `progress`   | the agent's own progress bar (`set-progress`)                           |
/// | `startedBy`  | another agent started it                                                |
/// | `background` | its shells' background commands (gear and count); a row's count badge   |
/// | `mail`       | mail it hasn't been told about, else its mail-recipient envelope        |
/// | `time`       | the idle time, or how soon a limit lifts; a file's editor mark          |
/// | `state`      | the state icon or working cog; a collapsed row's attention dot          |
enum RowSlot: CaseIterable {
  case close, progress, startedBy, background, mail, time, state

  /// The space between two slots.
  static let spacing: CGFloat = 4

  /// The widest text the time slot shows (`23h`, `now`, `12d`), in the caption font.
  static let timeSizer = "000d"

  var width: CGFloat {
    switch self {
    case .close: 14
    case .progress: 36
    case .startedBy: 16
    case .background: 28
    case .mail: 16
    // Sized by `timeSizer` (see `rowSlot`); this is its floor.
    case .time: 26
    case .state: Self.stateFrame(.small)
    }
  }

  /// The slot's width at a Sidebar icon size: the state slot grows with its icon
  /// (macs-12), the rest stay as they are.
  func width(_ size: SidebarRowSize) -> CGFloat {
    self == .state ? Self.stateFrame(size) : width
  }

  /// The state icon's frame, 16 / 18 / 20 at small / medium / large (spec 044935): it
  /// follows the row's font, so its frame does too.
  static func stateFrame(_ size: SidebarRowSize) -> CGFloat {
    switch size {
    case .small: 16
    case .large: 20
    default: 18
    }
  }

  /// The working cog, 14 / 16 / 18: two points inside the state frame. The rows' cog and
  /// the transcript's working cog both take it, so they are the same size (item 131522).
  static func cog(_ size: SidebarRowSize) -> CGFloat { stateFrame(size) - 2 }

  /// The slots from `first` to `last`, in order: a row's run of blanks.
  static func run(_ first: RowSlot, through last: RowSlot) -> [RowSlot] {
    let all = allCases
    guard let start = all.firstIndex(of: first), let end = all.firstIndex(of: last), start <= end
    else { return [] }
    return Array(all[start...end])
  }
}

extension View {
  /// The view in its slot: centred (the time trailing), at the slot's width whether or not
  /// the view draws anything.
  func rowSlot(_ slot: RowSlot) -> some View {
    ZStack(alignment: slot == .time ? .trailing : .center) {
      RowSlotSizer(slot: slot)
      self
    }
  }
}

/// What holds a slot's width open: a clear frame, or for the time slot its widest label,
/// hidden, so a tick never resizes the row.
private struct RowSlotSizer: View {
  let slot: RowSlot
  @Environment(\.sidebarRowSize) private var rowSize

  var body: some View {
    if slot == .time {
      Text(RowSlot.timeSizer).font(.caption).monospacedDigit().hidden()
        .frame(minWidth: slot.width, alignment: .trailing)
    } else {
      Color.clear.frame(width: slot.width(rowSize), height: 1)
    }
  }
}

/// A run of blank slots, for a row that has nothing in them.
struct BlankRowSlots: View {
  let slots: [RowSlot]

  init(_ first: RowSlot, through last: RowSlot) {
    slots = RowSlot.run(first, through: last)
  }

  var body: some View {
    ForEach(slots, id: \.self) { slot in
      RowSlotSizer(slot: slot)
    }
  }
}
