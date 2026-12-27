import os

/// The app's signposter for what may make it feel slow (175721): one, shared by the app and
/// `MacsTerminal`, under the log subsystem. Instruments shows it as category `responsiveness`.
package enum Signposts {
  package static let responsiveness = OSSignposter(subsystem: AppLogLevel.subsystem, category: "responsiveness")
}
