import Foundation

/// The one way the MCP OAuth code reaches the network, so tests can answer for a server.
package protocol McpOAuthHTTP: Sendable {
  /// Sends `request` and returns the body and the response, whatever its status.
  /// Throws only when no HTTP answer came back.
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real network, through an ephemeral URLSession: no cookies, no cache, and no
/// redirects followed. A 307 or 308 would send a token request's body (the code and
/// verifier, or the refresh token) on to wherever it points, another site or plain http,
/// so every 3xx comes back as the answer: `getJSON` reads it as no document, and a token
/// request as `tokenRefused`.
package struct McpOAuthURLSession: McpOAuthHTTP {
  private let session: URLSession

  package init(timeout: TimeInterval = 30) {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = timeout
    config.httpCookieStorage = nil
    config.urlCache = nil
    session = URLSession(
      configuration: config, delegate: McpOAuthNoRedirects(), delegateQueue: nil)
  }

  /// The request a redirect may go on to: none, ever.
  package static func follow(_ response: HTTPURLResponse, to request: URLRequest)
    -> URLRequest?
  {
    nil
  }

  package func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw McpOAuthFailure.unreachable }
    return (data, http)
  }
}

/// The session's delegate: it refuses every redirect (`McpOAuthURLSession.follow`).
final class McpOAuthNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(McpOAuthURLSession.follow(response, to: request))
  }
}

extension McpOAuthHTTP {
  /// GETs `url` as JSON and decodes it; nil for any answer but a 200 that decodes.
  func getJSON<T: Decodable & Sendable>(_ type: T.Type, _ url: URL) async -> T? {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (data, response) = try? await send(request), response.statusCode == 200 else {
      return nil
    }
    return try? JSONDecoder().decode(T.self, from: data)
  }

  /// POSTs a form (`application/x-www-form-urlencoded`), as the token and revocation
  /// endpoints take it.
  func postForm(_ url: URL, _ fields: [(String, String)]) async throws -> (Data, HTTPURLResponse)
  {
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = Data(McpOAuthForm.encode(fields).utf8)
    do { return try await send(request) } catch { throw McpOAuthFailure.unreachable }
  }
}

/// Form encoding for OAuth requests: only the unreserved characters go as they are.
package enum McpOAuthForm {
  private static let unreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  package static func escape(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
  }

  package static func encode(_ fields: [(String, String)]) -> String {
    fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
  }
}
