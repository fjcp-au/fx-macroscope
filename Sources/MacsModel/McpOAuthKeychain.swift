import Foundation
import Security

/// Where the MCP servers' token sets are kept; one item per server key.
package protocol McpOAuthTokenKeeping: Sendable {
  func load(_ key: McpServerKey) throws -> McpOAuthTokenSet?
  func save(_ set: McpOAuthTokenSet, for key: McpServerKey) throws
  func delete(_ key: McpServerKey) throws
  /// Every key with a stored set, so a launch can pick them up.
  func keys() throws -> [McpServerKey]
}

/// The Keychain (the design's "The Keychain"): one generic password per server, service
/// `au.fjcp.fx-macroscope.mcp-oauth`, the key as its account, the set as JSON.
///
/// The legacy keychain, as `SharingTokenStore` uses: `scripts/make-app` signs with no
/// entitlements file (and ad hoc when there's no identity), so the data-protection
/// keychain, which needs a `keychain-access-groups` entitlement with a team ID, isn't open
/// to it. The legacy item's default access list trusts only the app that made it.
package struct McpOAuthKeychainStore: McpOAuthTokenKeeping {
  package static let service = "au.fjcp.fx-macroscope.mcp-oauth"

  package init() {}

  package func load(_ key: McpServerKey) throws -> McpOAuthTokenSet? {
    var query = base(key)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else {
      throw McpOAuthFailure.keychain
    }
    return try? JSONDecoder().decode(McpOAuthTokenSet.self, from: data)
  }

  package func save(_ set: McpOAuthTokenSet, for key: McpServerKey) throws {
    let data = try JSONEncoder().encode(set)
    var add = base(key)
    add[kSecValueData as String] = data
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    add[kSecAttrLabel as String] = "FXMacroscope MCP sign-in (\(key.origin.host ?? "server"))"
    let status = SecItemAdd(add as CFDictionary, nil)
    if status == errSecDuplicateItem {
      let update = [kSecValueData as String: data]
      guard SecItemUpdate(base(key) as CFDictionary, update as CFDictionary) == errSecSuccess
      else { throw McpOAuthFailure.keychain }
    } else if status != errSecSuccess {
      throw McpOAuthFailure.keychain
    }
  }

  package func delete(_ key: McpServerKey) throws {
    let status = SecItemDelete(base(key) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw McpOAuthFailure.keychain
    }
  }

  package func keys() throws -> [McpServerKey] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecReturnAttributes as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var items: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &items)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess, let found = items as? [[String: Any]] else {
      throw McpOAuthFailure.keychain
    }
    return found.compactMap { ($0[kSecAttrAccount as String] as? String).flatMap(McpServerKey.init) }
  }

  private func base(_ key: McpServerKey) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecAttrAccount as String: key.description,
    ]
  }
}
