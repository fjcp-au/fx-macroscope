import AppKit
import Foundation
import Observation
import MacsModel

/// How a session's pane is split between its view and its conversation, dragged by
/// The human and remembered per kind in this Mac's settings, for every window:
///
/// - a file session's: the conversation on the left, the view (editor or viewer) on the
///   right (swapped in v1.128.0); View › Hide/Show Conversation (no key since
///   2 Dec, item 091434) hides the conversation
///
/// A folder session's pane has no split since macs-9: its shells show in the main column
/// or the side slots (`WindowPanels`).
@MainActor
@Observable
final class FileSessionLayout {
  static let shared = FileSessionLayout()

  /// The pane's kinds, each with its own split.
  enum Split: String, CaseIterable, Hashable {
    case editor
    case viewer

    init(_ kind: ViewerSession.Kind) {
      switch kind {
      case .editor: self = .editor
      case .viewer: self = .viewer
      }
    }

    /// The left side's share when nothing has been dragged: the conversation's 40%
    /// leaves the file its 60%.
    var defaultFraction: Double { 0.4 }

    fileprivate var fractionKey: String { "fileSession.\(rawValue).transcriptSplit" }

    fileprivate var shownKey: String { "fileSession.\(rawValue).transcriptShown" }
  }

  /// The left side's share of the pane's width when both sides show.
  private var fractions: [Split: Double] = [:]
  /// Whether both sides show: a file session's conversation.
  private var shown: [Split: Bool] = [:]
  @ObservationIgnored private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    for split in Split.allCases {
      if let fraction = defaults.object(forKey: split.fractionKey) as? Double {
        fractions[split] = Self.clamp(fraction)
      }
      if let isShown = defaults.object(forKey: split.shownKey) as? Bool {
        shown[split] = isShown
      }
    }
  }

  /// The conversation's share of a file session when nothing has been dragged.
  static let defaultFraction = 0.4
  /// Neither side goes narrower than this share.
  static let minimumFraction = 0.25
  static let maximumFraction = 0.8
  /// Neither side goes narrower than this many points.
  static let minimumWidth: CGFloat = 220

  static func clamp(_ fraction: Double) -> Double {
    min(max(fraction, minimumFraction), maximumFraction)
  }

  func fraction(_ split: Split) -> Double {
    fractions[split] ?? split.defaultFraction
  }

  func setFraction(_ fraction: Double, for split: Split) {
    let clamped = Self.clamp(fraction)
    guard clamped != fractions[split] else { return }
    fractions[split] = clamped
    defaults.set(clamped, forKey: split.fractionKey)
  }

  /// Whether both sides show: shown unless hidden.
  func isShown(_ split: Split) -> Bool { shown[split] ?? true }

  func isTranscriptShown(_ kind: ViewerSession.Kind) -> Bool { isShown(Split(kind)) }

  func setShown(_ isShown: Bool, for split: Split) {
    guard isShown != self.isShown(split) else { return }
    shown[split] = isShown
    defaults.set(isShown, forKey: split.shownKey)
  }

  /// The menu's Hide/Show Conversation: for this kind of file session.
  func toggleTranscript(_ kind: ViewerSession.Kind) {
    setShown(!isTranscriptShown(kind), for: Split(kind))
  }

  /// The view's width in a pane `width` wide: its share, kept clear of the minimums.
  static func viewWidth(fraction: Double, in width: CGFloat, divider: CGFloat) -> CGFloat {
    let usable = max(0, width - divider)
    guard usable > 2 * minimumWidth else { return usable * fraction }
    return min(max(usable * fraction, minimumWidth), usable - minimumWidth)
  }

  /// The share a drag to `x` (the divider's centre, from the pane's left edge) gives.
  static func fraction(dragTo x: CGFloat, in width: CGFloat, divider: CGFloat) -> Double {
    let usable = max(1, width - divider)
    return clamp(Double((x - divider / 2) / usable))
  }

  /// The item's title in the View menu (File's dropped by the tour's finding 35;
  /// Transcript until item 140632: what shows or hides is the transcript and the composer).
  static func menuTitle(shown: Bool) -> String {
    shown ? "Hide Conversation" : "Show Conversation"
  }
}

extension ViewerSession.Kind {
  /// Its name in the settings' keys.
  var settingName: String {
    switch self {
    case .editor: "editor"
    case .viewer: "viewer"
    }
  }
}
