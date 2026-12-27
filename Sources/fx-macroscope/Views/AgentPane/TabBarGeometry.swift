import CoreGraphics

/// The look every tab bar in the window shares (the Finder tabs design, "The look"): one
/// rounded track across the bar, the tabs sharing it equally, the front one a raised
/// lozenge, hairlines between the tabs behind. The fills are fractions of `labelColor`; the
/// percentages are a start, to be tuned beside the human's screenshot, in dark mode.
enum TabBarLook {
  /// The track's height, inside the bar's `ColumnHeaderLook.height`.
  static let trackHeight: CGFloat = 22
  /// The track's inset from the bar's top and bottom.
  static let verticalInset: CGFloat = 3
  /// The track's inset from the bar's sides.
  static let sideInset: CGFloat = 8
  /// The least share of the track a tab gets; past it, the tabs run on past the track's
  /// end, clipped.
  static let leastShare: CGFloat = 64
  /// The front lozenge, this far inside its tab's share.
  static let frontInset: CGFloat = 2
  /// The track's fill: a faint lift over the window.
  static let trackOpacity: CGFloat = 0.07
  /// The front lozenge's fill.
  static let frontOpacity: CGFloat = 0.16
  /// A tab behind, under the pointer.
  static let hoverOpacity: CGFloat = 0.04
  /// The front lozenge's shadow: black, blurred, a point down.
  static let shadowOpacity: CGFloat = 0.3
  static let shadowBlur: CGFloat = 2
  static let shadowOffset: CGFloat = 1
  /// A hairline between two tabs behind, centred in the track's height.
  static let hairlineWidth: CGFloat = 1
  static let hairlineHeight: CGFloat = 14
  /// The ✕ and the pop-out: square, pinned this far in from the tab's left and right edges.
  static let buttonSize: CGFloat = 14
  static let buttonInset: CGFloat = 4
  /// The gap between the centred group and a button's room, or a tab's edge.
  static let contentGap: CGFloat = 4

  /// The corner radius of the track and the front lozenge: half the height, a capsule.
  /// The design asked for the navbar lozenges' corners, which were capsules (tour finding
  /// 61), as the toolbar's glass surrounds are. So the bar takes the same shape, half its
  /// height, rather than a copied radius, and the front lozenge, 2 points inside, stays
  /// concentric.
  static func capsuleRadius(_ rect: CGRect) -> CGFloat {
    max(0, min(rect.size.width, rect.size.height)) / 2
  }
}

/// Where a tab bar's parts go, from its bounds alone (the Finder tabs design, step 1): the
/// track, each tab's share of it, the front lozenge, the hover fill, the hairlines, and in
/// each tab its buttons' places and the room left for its centred group. Pure, so the
/// tests check it without a window. Vertically symmetric, so it holds in a flipped view too.
struct TabBarGeometry: Equatable {
  /// The rounded track: inset from the bar's edges, empty when the bar is narrower than
  /// its insets.
  let track: CGRect
  /// Each tab's share of the track, in order, with no gap: equal to the point, never under
  /// `TabBarLook.leastShare`, so many tabs run on past the track's end.
  let tabs: [CGRect]
  /// The front tab's raised lozenge; nil with no tab in front, or an empty track.
  let frontLozenge: CGRect?
  /// The hovered tab's fill; nil when no tab is hovered, or the hovered one is in front.
  let hoverFill: CGRect?
  /// The hairlines: one between each pair of neighbours inside the track, none beside the
  /// front tab. A hovered tab keeps its hairlines.
  let hairlines: [CGRect]

  init(bounds: CGRect, count: Int, front: Int?, hovered: Int? = nil) {
    let look = TabBarLook.self
    let width = max(0, bounds.width - 2 * look.sideInset)
    let height = max(0, min(look.trackHeight, bounds.height - 2 * look.verticalInset))
    let origin = CGPoint(x: bounds.minX + look.sideInset, y: bounds.midY - height / 2)
    let count = max(0, count)
    guard width > 0, height > 0 else {
      track = CGRect(origin: origin, size: .zero)
      tabs = Array(repeating: track, count: count)
      frontLozenge = nil
      hoverFill = nil
      hairlines = []
      return
    }
    let track = CGRect(origin: origin, size: CGSize(width: width, height: height))
    self.track = track
    // Each edge rounded to the point, so the shares differ by a point at most, leave no gap
    // and end at the track's end.
    let share = count == 0 ? 0 : width / CGFloat(count)
    let step = max(share, look.leastShare)
    var edges = (0...count).map { index in
      track.minX + (step == share ? (CGFloat(index) * step).rounded() : CGFloat(index) * step)
    }
    // A fractional track would leave the last rounded edge up to half a point off its end.
    if step == share { edges[count] = track.maxX }
    let tabs = (0..<count).map { index in
      CGRect(x: edges[index], y: track.minY, width: edges[index + 1] - edges[index], height: height)
    }
    self.tabs = tabs
    func lozenge(_ index: Int?) -> CGRect? {
      guard let index, tabs.indices.contains(index) else { return nil }
      return Self.inset(tabs[index], dx: look.frontInset, dy: look.frontInset)
    }
    frontLozenge = lozenge(front)
    hoverFill = hovered == front ? nil : lozenge(hovered)
    let lineHeight = min(look.hairlineHeight, height)
    hairlines = tabs.indices.dropLast().compactMap { left in
      let x = tabs[left].maxX
      guard front != left, front != left + 1, x < track.maxX else { return nil }
      return CGRect(
        x: x - look.hairlineWidth / 2, y: track.midY - lineHeight / 2,
        width: look.hairlineWidth, height: lineHeight)
    }
  }

  /// Where tab `index`'s ✕ goes: pinned at its left edge.
  func closeButton(_ index: Int) -> CGRect {
    button(index, x: { $0.minX + TabBarLook.buttonInset })
  }

  /// Where tab `index`'s pop-out goes: pinned at its right edge.
  func popOutButton(_ index: Int) -> CGRect {
    button(index, x: { $0.maxX - TabBarLook.buttonInset - TabBarLook.buttonSize })
  }

  /// The room for tab `index`'s centred group (its icon, name and progress). A tab with a
  /// ✕ or a pop-out keeps a button's room on each side, shown or not, so a hover never moves
  /// the name; one without keeps a small gap. Never negative: a sliver of a tab leaves none.
  func content(_ index: Int, hasButtons: Bool) -> CGRect {
    guard tabs.indices.contains(index) else { return .zero }
    let look = TabBarLook.self
    let margin =
      hasButtons ? look.buttonInset + look.buttonSize + look.contentGap : 2 * look.contentGap
    return Self.inset(tabs[index], dx: margin, dy: 0)
  }

  /// The margin `content` keeps on each side of a tab with buttons (tests, and the strip's
  /// least room for a name).
  static var buttonMargin: CGFloat {
    TabBarLook.buttonInset + TabBarLook.buttonSize + TabBarLook.contentGap
  }

  private func button(_ index: Int, x: (CGRect) -> CGFloat) -> CGRect {
    guard tabs.indices.contains(index) else { return .zero }
    let tab = tabs[index]
    let size = min(TabBarLook.buttonSize, tab.height, tab.width)
    return CGRect(x: x(tab), y: tab.midY - size / 2, width: size, height: size)
  }

  /// `rect` inset, shrinking to an empty rect at its centre, never a negative one.
  private static func inset(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
    let width = max(0, rect.width - 2 * dx)
    let height = max(0, rect.height - 2 * dy)
    return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
  }
}
