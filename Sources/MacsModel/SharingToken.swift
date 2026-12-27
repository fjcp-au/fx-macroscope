import Foundation
import Security

/// The Mac's one sharing secret: every window shared through its harness listens for
/// phones presenting it (`?t=` in the pairing link). Made once, kept in the Keychain, so
/// the phone pairs once and its pairing survives relaunches.
package struct SharingToken: Equatable, Sendable {
  package let raw: String

  /// 128 bits of `SecRandom`, base64url without padding.
  package init() {
    var bytes = [UInt8](repeating: 0, count: 16)
    let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
    raw = Self.encode(bytes)
  }

  /// Wraps an existing token (restored from the Keychain).
  package init(existing raw: String) {
    self.raw = raw
  }

  /// Base64url without padding: the one spelling safe in a URL's query string.
  package static func encode(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

/// Keeps the sharing token: the Keychain in production, a double in tests.
@MainActor
package protocol SharingTokenKeeping {
  func save(_ token: SharingToken, for account: String) throws
  func load(for account: String) -> SharingToken?
}

/// The sharing token in the login Keychain: a generic-password item keyed by service and
/// account (`WindowManager.macTokenAccount`). A failed save is a warning in the share
/// popover, never fatal.
@MainActor
package struct SharingTokenStore: SharingTokenKeeping {
  package init() {}

  /// The Keychain service; the name is historical, kept so the phone's pairing carries
  /// on.
  package static let service = "au.fjcp.fx-macroscope.publish"

  /// Saves `token` under `account`, replacing any previous one.
  package func save(_ token: SharingToken, for account: String) throws {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecAttrAccount as String: account,
    ]
    var query = base
    query[kSecValueData as String] = Data(token.raw.utf8)
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let status = SecItemAdd(query as CFDictionary, nil)
    if status == errSecDuplicateItem {
      let update = [kSecValueData as String: Data(token.raw.utf8)]
      let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
      guard updateStatus == errSecSuccess else { throw Failure(status: updateStatus) }
    } else if status != errSecSuccess {
      throw Failure(status: status)
    }
  }

  /// The stored token for `account`, or nil when there is none.
  package func load(for account: String) -> SharingToken? {
    var item: CFTypeRef?
    let status = SecItemCopyMatching(
      [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Self.service,
        kSecAttrAccount as String: account,
        kSecReturnData as String: true,
      ] as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data,
      let raw = String(data: data, encoding: .utf8)
    else { return nil }
    return SharingToken(existing: raw)
  }

  /// The Keychain APIs report failures as OSStatus codes; this wraps them for the popover.
  package struct Failure: Error, Equatable {
    package init(status: OSStatus) {
      self.status = status
    }

    package let status: OSStatus
    package var localizedDescription: String {
      "Keychain error (code \(status)). Sharing keeps its token in the Keychain; try again, "
        + "or grant FXMacroscope access in System Settings › Privacy & Security."
    }
  }
}
