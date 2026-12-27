import Foundation

/// The OAuth client FXMacroscope signs in as, for one server: its id and the loopback port
/// its redirect was registered with.
package struct McpOAuthClient: Equatable, Sendable, Codable {
  package var clientID: String
  package var redirectPort: UInt16
  /// Whether it came from dynamic registration (so a refused port may register again).
  package var registered: Bool

  package init(clientID: String, redirectPort: UInt16, registered: Bool) {
    self.clientID = clientID
    self.redirectPort = redirectPort
    self.registered = registered
  }

  /// The redirect URI for the loopback callback (RFC 8252 §7.3).
  package var redirectURI: String { McpOAuthClient.redirectURI(port: redirectPort) }

  package static func redirectURI(port: UInt16) -> String {
    "http://127.0.0.1:\(port)/callback"
  }
}

/// Registration (the design's "Registration"): the config's `client-id` if there is one,
/// else dynamic registration (RFC 7591) as a native public client, else a fixed failure.
package struct McpOAuthRegistration: Sendable {
  package let http: any McpOAuthHTTP

  package init(http: any McpOAuthHTTP) { self.http = http }

  package func client(
    for server: McpAuthServerMetadata, config: McpOAuthConfig, port: UInt16
  ) async throws -> McpOAuthClient {
    if let clientID = config.clientID, !clientID.isEmpty {
      return McpOAuthClient(clientID: clientID, redirectPort: port, registered: false)
    }
    guard let endpoint = server.registrationEndpoint else {
      throw McpOAuthFailure.needsClientID
    }
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONEncoder().encode(Request(port: port))
    let data: Data
    let response: HTTPURLResponse
    do { (data, response) = try await http.send(request) } catch {
      throw McpOAuthFailure.unreachable
    }
    guard (200..<300).contains(response.statusCode),
      let answer = try? JSONDecoder().decode(Answer.self, from: data), !answer.clientID.isEmpty
    else { throw McpOAuthFailure.registrationFailed }
    return McpOAuthClient(clientID: answer.clientID, redirectPort: port, registered: true)
  }

  struct Request: Encodable, Equatable {
    var clientName = "FXMacroscope"
    var redirectURIs: [String]
    var grantTypes = ["authorization_code", "refresh_token"]
    var responseTypes = ["code"]
    var tokenEndpointAuthMethod = "none"
    var applicationType = "native"

    init(port: UInt16) { redirectURIs = [McpOAuthClient.redirectURI(port: port)] }

    enum CodingKeys: String, CodingKey {
      case clientName = "client_name"
      case redirectURIs = "redirect_uris"
      case grantTypes = "grant_types"
      case responseTypes = "response_types"
      case tokenEndpointAuthMethod = "token_endpoint_auth_method"
      case applicationType = "application_type"
    }
  }

  struct Answer: Decodable {
    var clientID: String

    enum CodingKeys: String, CodingKey { case clientID = "client_id" }
  }
}
