import AppKit
import MacsShared
import MacsSharedCore

/// What a host passes a row's icon beside its look (the agent and worker states design,
/// macs-1): the row's background, which the palette's colours are flattened over, and the
/// working icon's top speed.
enum RowIconHost {
  /// The sidebar's rows: the window's background, which the sidebar's material is closest
  /// to (a dynamic colour, resolved in the icon's appearance).
  static let sidebar: NSColor = .windowBackgroundColor

  /// The list's row `row`: its stripe of the alternating rows.
  static func listStripe(_ row: Int) -> NSColor {
    let stripes = NSColor.alternatingContentBackgroundColors
    guard !stripes.isEmpty, row >= 0 else { return .controlBackgroundColor }
    return stripes[row % stripes.count]
  }
}

extension RowIconLook {
  /// The top speed of the icon working: half for a shell's cog (item 043152), full for an
  /// agent's sparkle.
  var topSpeed: Double { shape == .cog ? SpinnerPhysics.shellSpeed : SpinnerPhysics.fullSpeed }
}
