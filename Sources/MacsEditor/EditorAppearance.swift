import AppKit

/// The one thing the editor asks of the app about looks: how a colour is fixed for the
/// appearance the app wears. The app always draws dark (`AppAppearance`), and sets
/// `resolve` to `AppAppearance.resolved` before its first window; until then, and in the
/// editor's own tests, a colour is used as it is.
@MainActor
package enum EditorAppearance {
  /// `color` as it draws in the app's appearance, fixed, for colours handed to code that
  /// might resolve them elsewhere (the highlighting theme).
  package static var resolve: (NSColor) -> NSColor = { $0 }
}
