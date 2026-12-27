import Foundation

/// `[macroharness] resume`: whether the macro harness resumes the agents that were running when
/// the app last quit, and how (fx-agents-arch's `docs/resume-after-relaunch-design.md`).
///
/// - **`auto`** (the default): the harness resumes them at once, in a paced queue, and the
///   sidebar's "Resumer" row shows it
/// - **`ask`:** the queue is built and everything is held until the human says go (Resume now)
/// - **`off`:** nothing is resumed
///
/// The harness reads the key, and FXMacroscope reads it (`MacroSpaceConfig.resume`). Since
/// macs-5 the app no longer writes it: the human sets it by asking an agent. A change takes
/// effect when the window's harness next starts.
package enum ResumeSetting: String, CaseIterable, Hashable, Sendable {
  case auto
  case ask
  case off

  /// The config table and key.
  package static let table = "macroharness"
  package static let key = "resume"

  /// What a setting that is not in any file means.
  package static let standard = ResumeSetting.auto

  /// The option a harness is started with for this once (Option held as the window
  /// opens): `--resume ask` takes `ask` over what the files say, for that run only. Not in
  /// any file, and no other value is sent. It was the `FX_MACROHARNESS_RESUME` variable
  /// until fx-agents-arch's `docs/2026-11-29-own-environment-variables-design.md`.
  package static let onceOption = "--resume"

  /// The menu item's words.
  package var title: String {
    switch self {
    case .auto: "Automatically"
    case .ask: "Ask First"
    case .off: "Off"
    }
  }

  /// One line on what it does, for a tooltip.
  package var detail: String {
    switch self {
    case .auto: "Agents that were running resume on their own, a few at a time."
    case .ask: "Agents that were running are held until you choose Resume now."
    case .off: "Agents that were running are not resumed."
    }
  }
}
