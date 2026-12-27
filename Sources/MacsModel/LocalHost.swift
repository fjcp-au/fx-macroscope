import Foundation
import SystemConfiguration

/// This Mac's network names: the host in the sharing pairing link. In Model so Terminal
/// and App can both use it.
package enum LocalHost {
  /// The pairing URL's host for the network the phone is on: mDNS `label.local` on the
  /// LAN ("example-mac.local": the Bonjour local host name, System Settings › General ›
  /// Sharing › Local hostname, the name mDNS actually answers to; earlier builds slugged
  /// the computer name always, which breaks for "Sam’s MacBook Air", review ISSUE-009),
  /// bare `label` (MagicDNS) over Tailscale — a Tailscale domain has no `.local`
  /// and MagicDNS answers the bare name. Same Bonjour label either way; only the
  /// suffix changes.
  package static func pairingName(tailscale: Bool) -> String {
    let bonjour = SCDynamicStoreCopyLocalHostName(nil).map { String($0) }
    let label = label(bonjour: bonjour, computerName: Host.current().localizedName)
    return tailscale ? label : label + ".local"
  }

  /// The DNS label for `pairingName(tailscale:)`: the Bonjour name when set, else the computer name
  /// reduced to what a label may hold — letters, digits and hyphens, the way macOS
  /// derives the default local host name ("Sam’s MacBook Air" → "sams-macbook-air").
  /// Lowercased (mDNS matching is case-insensitive).
  package static func label(bonjour: String?, computerName: String?) -> String {
    if let bonjour, !bonjour.isEmpty { return bonjour.lowercased() }
    let words = (computerName ?? "")
      .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
      .lowercased()
      .split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" || $0 == "." })
      .map { $0.filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }
      .filter { !$0.isEmpty }
    return words.isEmpty ? "mac" : words.joined(separator: "-")
  }
}
