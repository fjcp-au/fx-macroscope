import AppKit
import SwiftUI

/// The look of a plain pane's sections (fx-agents-arch's
/// `docs/2026-11-30-macroscope-pacer-pane-design.md`, decisions 3 and 6): a thin divider,
/// then a small grey title, then the content, with no box, as in Finder's Get Info. Plain
/// constants, so `QuietSection` and an AppKit twin (the Audit trail's) draw the same look.
enum QuietSectionLook {
  /// The title: `.subheadline` semibold.
  static let titleFont = Font.subheadline.weight(.semibold)
  /// The title's colour: secondary.
  static let titleColor = Color.secondary
  /// The AppKit twins of the title's font and colour.
  static var titleNSFont: NSFont {
    .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
  }
  static let titleNSColor = NSColor.secondaryLabelColor
  /// The divider over each section but the first.
  static let showsDivider = true
  /// Between the divider and the title.
  static let dividerSpacing: CGFloat = 10
  /// Between the title and the content.
  static let titleSpacing: CGFloat = 6
  /// Between one section and the next.
  static let sectionSpacing: CGFloat = 14
}

/// One section of a plain pane: a `Divider` (none above the first section), its title in
/// `QuietSectionLook`'s font and colour, then its content.
struct QuietSection<Content: View>: View {
  let title: String
  var isFirst = false
  @ViewBuilder var content: Content

  /// The title's font and colour, read from the look.
  var titleFont: Font { QuietSectionLook.titleFont }
  var titleColor: Color { QuietSectionLook.titleColor }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !isFirst && QuietSectionLook.showsDivider {
        Divider().padding(.bottom, QuietSectionLook.dividerSpacing)
      }
      Text(title)
        .font(titleFont)
        .foregroundStyle(titleColor)
        .accessibilityAddTraits(.isHeader)
        .padding(.bottom, QuietSectionLook.titleSpacing)
      content
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
