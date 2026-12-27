import AppKit
import MacsModel
import SwiftUI

/// The pointing hand over every active link in drawn text, and only there (v1.139.0).
///
/// SwiftUI's `Text` handles a link's click itself but never changes the pointer, and
/// offers no hit test for its runs. So `LinkedText` lays the same text out a second
/// time, behind the first, through a `TextRenderer` that draws nothing and records
/// where the link runs fell (their rects, in the text's own coordinates); the visible
/// `Text` keeps its links, its selection and its clicks, and a continuous hover over it
/// asks those rects whether the pointer is on a link.
///
/// A link is *active* when a click on it does something: `\.linkIsActive` says so per
/// URL (everything is, unless a surface knows better, as a viewer does for an anchor
/// its document lacks). An inactive link keeps the arrow.

/// Marks a text segment as an active link to `url`, for the recorder to find in the layout.
struct ActiveLinkMark: TextAttribute {
  let url: URL
}

/// The rects of the active link runs in a laid-out text, each with its link. Written by
/// the renderer as the text is drawn, read by the hover handler; both run on the main
/// thread.
final class LinkRects: @unchecked Sendable {
  private(set) var all: [(rect: CGRect, url: URL)] = []

  func set(_ rects: [(rect: CGRect, url: URL)]) { all = rects }

  /// Whether `point` falls on a link run.
  func contains(_ point: CGPoint) -> Bool { link(at: point) != nil }

  /// The link whose run `point` falls on, if any.
  func link(at point: CGPoint) -> URL? { all.first { $0.rect.contains(point) }?.url }
}

/// Draws nothing; records where `ActiveLinkMark` runs sit.
struct LinkRecorder: TextRenderer {
  let rects: LinkRects

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    var found: [(rect: CGRect, url: URL)] = []
    for line in layout {
      for run in line {
        if let mark = run[ActiveLinkMark.self] { found.append((run.typographicBounds.rect, mark.url)) }
      }
    }
    rects.set(found)
  }
}

/// A surface's right-click menu for a link in its drawn text: the link's row's menu
/// (`AppModel.linkMenuPlan`, 021502). Only the markdown viewer sets one (`\.linkMenu`);
/// with none, a block keeps SwiftUI's own menu.
struct LinkMenu {
  /// The link's items, in groups: its row's, or a link with no row's, then the Link group.
  let plan: @MainActor (URL) -> [[RowMenuEntry]]
  /// Runs an item (`AppModel.perform`).
  let perform: @MainActor (RowMenuEntry) -> Void
  /// Attach Agent ▸'s choice: the file joins the folder agent.
  let adopt: @MainActor (URL, Session.ID) -> Void
  /// The block's text, copied by the menu's Copy when nothing in the responder chain
  /// takes `copy:` (no selection to copy).
  let copyText: @MainActor (String) -> Void
}

private struct LinkMenuKey: EnvironmentKey {
  static var defaultValue: LinkMenu? { nil }
}

extension EnvironmentValues {
  /// The link menu of the surface; nil (the default) leaves a block's menu alone.
  var linkMenu: LinkMenu? {
    get { self[LinkMenuKey.self] }
    set { self[LinkMenuKey.self] = newValue }
  }
}

/// Which links are active: all of them, or those the document has a target for.
/// A value (not a closure), so the environment can tell when it changed.
struct LinkPredicate: Equatable, Sendable {
  /// The `#anchor` slugs the document has headings for; nil means every link is active.
  var anchors: Set<String>?

  static let all = LinkPredicate(anchors: nil)

  func callAsFunction(_ url: URL) -> Bool {
    guard let anchors else { return true }
    return LinkActivity.isActive(url, anchors: anchors)
  }
}

extension EnvironmentValues {
  /// Whether a click on a link to this URL does anything here. Everything is active
  /// unless a surface says otherwise.
  @Entry var linkIsActive = LinkPredicate.all
}

/// What the viewer's rendered markdown counts as an active link: an `#anchor` only
/// when the document has a heading by that slug; anything else opens somewhere.
enum LinkActivity {
  static func isActive(_ url: URL, anchors: Set<String>) -> Bool {
    let link = url.absoluteString
    guard link.hasPrefix("#") else { return true }
    return anchors.contains(String(link.dropFirst()).removingPercentEncoding ?? "")
  }
}

/// Inline text from attributed segments, with the hand over its active links.
/// `segments` pairs each piece with the URL it links to, if any.
///
/// Only a block that HAS an active link carries the hover machinery (`LinkedTextWithHand`):
/// the continuous hover, the pointer style, the second text layout and their state. Every
/// one of those is a responder in SwiftUI's hover hit test, which runs after each render
/// pass (so, for each frame of a scroll), and a transcript is mostly link-less paragraphs,
/// list items and table cells. A block with no active link is the bare `Text`: its
/// selection and its clicks (an inactive link keeps the arrow and the click) are the same.
struct LinkedText: View {
  let segments: [(text: AttributedString, link: URL?)]

  @Environment(\.linkIsActive) private var isActive

  var body: some View {
    if Self.hasActiveLink(segments, isActive: isActive) {
      LinkedTextWithHand(segments: segments)
    } else {
      Self.visible(segments)
    }
  }

  /// Whether any segment links somewhere a click goes (`isActive` says where it does).
  nonisolated static func hasActiveLink(
    _ segments: [(text: AttributedString, link: URL?)], isActive: LinkPredicate
  ) -> Bool {
    segments.contains { $0.link.map(isActive.callAsFunction) ?? false }
  }

  /// The text as the reader sees it: links, selection and clicks are SwiftUI's own.
  static func visible(_ segments: [(text: AttributedString, link: URL?)]) -> Text {
    Text(segments.reduce(into: AttributedString()) { $0.append($1.text) })
  }
}

/// A `LinkedText` block with an active link: the visible text, and over it the hand.
private struct LinkedTextWithHand: View {
  let segments: [(text: AttributedString, link: URL?)]

  @Environment(\.linkIsActive) private var isActive
  @Environment(\.linkMenu) private var linkMenu
  @State private var rects = LinkRects()
  @State private var hovered: URL?

  var body: some View {
    LinkedText.visible(segments)
      .background(alignment: .topLeading) {
        measure.allowsHitTesting(false).accessibilityHidden(true)
      }
      .onContinuousHover { phase in
        switch phase {
        case .active(let point): hovered = rects.link(at: point)
        case .ended: hovered = nil
        }
      }
      .pointerStyle(hovered != nil ? .link : nil)
      .modifier(LinkMenuModifier(menu: linkMenu, hovered: hovered, text: plainText))
  }

  /// The block's text, without its links.
  private var plainText: String {
    segments.reduce(into: "") { $0 += String($1.text.characters) }
  }

  /// The same text again, its active links marked, drawn by the recorder (so, not at all).
  private var measure: some View {
    segments
      .reduce(Text("")) { whole, segment in
        let piece = Text(segment.text)
        guard let link = segment.link, isActive(link) else { return Text("\(whole)\(piece)") }
        return Text("\(whole)\(piece.customAttribute(ActiveLinkMark(url: link)))")
      }
      .textRenderer(LinkRecorder(rects: rects))
  }
}

/// A block's right-click menu, where the surface has a link menu: the hovered link's
/// plan, a divider between two groups and Attach Agent ▸ a submenu, or Copy off a
/// link: the selection, by `copy:` up the responder chain as the Edit menu sends it, else
/// the block's text. A surface's `linkMenu` is set once, so
/// the branch never flips under a live view (which would lose its selection).
private struct LinkMenuModifier: ViewModifier {
  let menu: LinkMenu?
  let hovered: URL?
  let text: String

  @ViewBuilder func body(content: Content) -> some View {
    if let menu {
      content.contextMenu {
        if let hovered {
          LinkPlanItems(menu: menu, hovered: hovered)
        } else {
          Button("Copy") {
            if !NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) {
              menu.copyText(text)
            }
          }
        }
      }
    } else {
      content
    }
  }
}

/// A hovered link's plan, as its right-click menu draws it. A view of its own, so the plan
/// (and Open With ▸'s question to the Mac) is made only as the menu is drawn, never at each
/// redraw of the block.
private struct LinkPlanItems: View {
  let menu: LinkMenu
  let hovered: URL

  var body: some View {
    let plan = menu.plan(hovered)
    ForEach(Array(plan.enumerated()), id: \.offset) { index, group in
      if index > 0 { Divider() }
      ForEach(group, id: \.command) { entry in item(entry, menu: menu) }
    }
  }

  /// A plan entry as SwiftUI draws it: Attach Agent ▸ and Open With ▸ submenus, a tick
  /// with its mark, a greyed entry with its reason.
  @ViewBuilder private func item(_ entry: RowMenuEntry, menu: LinkMenu) -> some View {
    if case .submenu(let groups) = entry.run {
      Menu {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
          if index > 0 { Divider() }
          ForEach(Array(group.enumerated()), id: \.offset) { _, sub in AnyView(item(sub, menu: menu)) }
        }
      } label: {
        PlanEntryLabel(entry: entry)
      }
    } else if case .adopt(let file, let choices) = entry.run {
      Menu {
        ForEach(choices, id: \.session) { choice in
          Button(choice.title) { menu.adopt(file, choice.session) }
        }
      } label: {
        PlanEntryLabel(entry: entry)
      }
    } else if entry.state == .on {
      Toggle(isOn: Binding(get: { true }, set: { _ in menu.perform(entry) })) { PlanEntryLabel(entry: entry) }
        .disabled(entry.disabledReason != nil).help(entry.disabledReason ?? "")
    } else {
      Button { menu.perform(entry) } label: { PlanEntryLabel(entry: entry) }
        .disabled(entry.disabledReason != nil).help(entry.disabledReason ?? "")
    }
  }
}
