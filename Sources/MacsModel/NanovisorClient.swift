import Foundation

/// How the client reaches FXNanovisor, so tests can answer for it.
package protocol NanovisorHTTP: Sendable {
  /// Sends `request` and returns the body and the response, whatever its status.
  /// Throws only when no HTTP answer came back.
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real network: an ephemeral URLSession, no cookies, no cache, a short timeout.
package struct NanovisorURLSession: NanovisorHTTP {
  private let session: URLSession

  package init() {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = NanovisorClient.timeout
    config.httpCookieStorage = nil
    config.urlCache = nil
    session = URLSession(configuration: config)
  }

  package func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }
}

/// Why a Restart did not go on; `notice` is the words shown to the human.
package enum NanovisorFailure: Error, Equatable {
  /// FXNanovisor did not answer.
  case notRunning
  /// The Keychain holds no token for this Mac.
  case noToken
  /// FXNanovisor answered `401`.
  case tokenRefused
  /// Any other refusal, with FXNanovisor's own words when it gave them.
  case refused(String)

  package var notice: String {
    switch self {
    case .notRunning:
      "FXMacroscope can't restart itself: FXNanovisor isn't running. Open FXNanovisor and try again, or quit and reopen FXMacroscope."
    case .noToken:
      "FXMacroscope has no token for this Mac yet. Share a window in FXMacroscope once, then try again."
    case .tokenRefused:
      "FXNanovisor turned down FXMacroscope's token. Quit and reopen FXNanovisor, then try again."
    case .refused(let words):
      "FXNanovisor refused the restart: \(words)"
    }
  }
}

/// FXMacroscope's one call to FXNanovisor: restart the app (the same `POST /v1/app/restart`
/// the phone sends), on this Mac, over loopback, with the Mac's token (fx-agents-arch's
/// `docs/designs/2026-12-09-021610-restart-menu-item-design.md`).
package struct NanovisorClient: Sendable {
  package static let baseURL = URL(string: "http://127.0.0.1:8765")!
  /// How long the status check, and each request, waits.
  package static let timeout: TimeInterval = 2

  private let base: URL
  private let token: String?
  private let http: NanovisorHTTP

  package init(
    token: String?, base: URL = NanovisorClient.baseURL,
    http: NanovisorHTTP = NanovisorURLSession()
  ) {
    self.token = token
    self.base = base
    self.http = http
  }

  /// `GET /v1/status`: FXNanovisor answers, and takes the token. Throws `NanovisorFailure`.
  package func checkRunning() async throws {
    let token = try requireToken()
    let (data, response) = try await send("GET", "/v1/status", token: token)
    try Self.expect(response, data, 200)
  }

  /// `POST /v1/app/restart`, body `{}`; `202` is the whole answer. Throws `NanovisorFailure`.
  package func restart() async throws {
    let token = try requireToken()
    let (data, response) = try await send("POST", "/v1/app/restart", token: token)
    try Self.expect(response, data, 202)
  }

  private func requireToken() throws -> String {
    guard let token, !token.isEmpty else { throw NanovisorFailure.noToken }
    return token
  }

  private func send(_ method: String, _ path: String, token: String) async throws -> (
    Data, HTTPURLResponse
  ) {
    var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: Self.timeout)
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if method == "POST" {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data("{}".utf8)
    }
    do {
      return try await http.send(request)
    } catch {
      throw NanovisorFailure.notRunning
    }
  }

  /// Maps an answer other than `ok` to its failure: `401`, else FXNanovisor's `error` words.
  private static func expect(_ response: HTTPURLResponse, _ data: Data, _ ok: Int) throws {
    if response.statusCode == ok { return }
    if response.statusCode == 401 { throw NanovisorFailure.tokenRefused }
    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let words = object?["error"] as? String ?? "status \(response.statusCode)"
    throw NanovisorFailure.refused(words)
  }
}
