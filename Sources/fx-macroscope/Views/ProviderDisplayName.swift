import Foundation

/// A provider's name as the human reads it, first in the info line (163713, fx-agents-arch
/// `docs/2026-12-02-provider-display-names-design.md`): the `display_name` MICA sends on
/// `provider-changed` when it has one ("Claude Code", "Fireworks", "Z.ai").
///
/// A MICA too old to send it gets the fallback, a guess from the provider's label
/// (`claude-code-opus`, `anthropic-opus`, `claude-code/opus`): "Claude Code", "Anthropic
/// API" or "OpenAI API"; any other label shows as it is. isos's `ProviderDisplayName` is
/// its twin.
enum ProviderDisplayName {
  /// Claude Code's name: the one provider whose account the info line shows (051920).
  static let claudeCode = "Claude Code"

  /// The known families: a label that is the prefix, or starts with it and a hyphen
  /// (`openai` also matches with no hyphen, as `openai*`), reads as the name.
  private static let families: [(prefix: String, name: String, anySuffix: Bool)] = [
    ("claude-code", claudeCode, false),
    ("anthropic", "Anthropic API", false),
    ("openai", "OpenAI API", true),
  ]

  /// `displayName` when MICA sent one; else the family `label` belongs to, matched on the
  /// part before its first `/` (a tier-run agent's `claude-code/opus`); else the label
  /// itself.
  static func of(_ label: String, displayName: String? = nil) -> String {
    if let displayName, !displayName.isEmpty { return displayName }
    let key = label.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
      .first.map { $0.lowercased() } ?? ""
    for family in families {
      if key == family.prefix || key.hasPrefix(family.prefix + "-")
        || (family.anySuffix && key.hasPrefix(family.prefix))
      {
        return family.name
      }
    }
    return label
  }

  /// A provider row's title in the Default provider list and the Provider menu (fx-agents-arch
  /// `docs/2026-12-03-distinct-account-provider-names-design.md`): the name the human reads, then
  /// the configured name in brackets, "Anthropic API (anthropic)"; the name alone when the two
  /// are the same (a provider of no known family).
  static func titled(_ name: String) -> String {
    let shown = of(name)
    return shown == name ? name : "\(shown) (\(name))"
  }
}
