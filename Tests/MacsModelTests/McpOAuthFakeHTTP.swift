import Foundation

@testable import MacsModel

/// A fake network for the MCP OAuth tests: answers by method and URL, records each request,
/// and answers 404 to anything it wasn't told about.
actor McpOAuthFakeHTTP: McpOAuthHTTP {
  struct Answer {
    var status: Int
    var headers: [String: String] = [:]
    var body: String = ""
  }

  private var answers: [String: [Answer]] = [:]
  private(set) var requests: [URLRequest] = []

  /// Queues an answer for `method url`; the last one queued repeats.
  func on(_ method: String, _ url: String, _ answer: Answer) {
    answers["\(method) \(url)", default: []].append(answer)
  }

  func onJSON(_ url: String, _ json: String) { on("GET", url, Answer(status: 200, body: json)) }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    requests.append(request)
    let url = request.url!
    let key = "\(request.httpMethod ?? "GET") \(url.absoluteString)"
    var answer = Answer(status: 404)
    if var queued = answers[key], let first = queued.first {
      answer = first
      if queued.count > 1 {
        queued.removeFirst()
        answers[key] = queued
      }
    }
    let response = HTTPURLResponse(
      url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
    return (Data(answer.body.utf8), response)
  }

  /// The URLs asked for, in order, as `METHOD url`.
  func asked() -> [String] {
    requests.map { "\($0.httpMethod ?? "GET") \($0.url!.absoluteString)" }
  }

  /// The form fields of the last request to `url`.
  func lastForm(_ url: String) -> [String: String] {
    guard let request = requests.last(where: { $0.url?.absoluteString == url }),
      let body = request.httpBody, let text = String(data: body, encoding: .utf8)
    else { return [:] }
    var fields: [String: String] = [:]
    for pair in text.split(separator: "&") {
      let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
      let name = parts[0].removingPercentEncoding ?? parts[0]
      let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
      fields[name] = value
    }
    return fields
  }

  /// The JSON body of the last request to `url`.
  func lastJSON(_ url: String) -> [String: String] {
    guard let request = requests.last(where: { $0.url?.absoluteString == url }),
      let body = request.httpBody,
      let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    else { return [:] }
    var flat: [String: String] = [:]
    for (name, value) in object {
      if let list = value as? [String] {
        flat[name] = list.joined(separator: " ")
      } else {
        flat[name] = "\(value)"
      }
    }
    return flat
  }
}

/// A fake loopback listener: `takenPorts` refuse to open, port 0 opens as `freePort`, and
/// `wait` answers with whatever `answer` makes of the state the listener accepts.
final class McpOAuthFakeListener: McpOAuthCallbackListening, @unchecked Sendable {
  private let lock = NSLock()
  private var accepts: (@Sendable (URLComponents) -> Bool)?
  private(set) var opened: [UInt16] = []
  private(set) var closed = false
  /// Every open and close, in order.
  private(set) var events: [String] = []
  var takenPorts: Set<UInt16> = []
  var freePort: UInt16 = 50_999
  /// The callback the browser sends, made from the authorization URL it was given.
  var callback: URLComponents?

  func open(port: UInt16, accepts: @escaping @Sendable (URLComponents) -> Bool) async throws
    -> UInt16
  {
    try lock.withLock {
      opened.append(port)
      events.append("open \(port)")
      guard !takenPorts.contains(port) else { throw McpOAuthFailure.noCallbackPort }
      self.accepts = accepts
      return port == 0 ? freePort : port
    }
  }

  func wait(timeout: TimeInterval) async throws -> URLComponents {
    try lock.withLock {
      guard let callback, let accepts, accepts(callback) else { throw McpOAuthFailure.timedOut }
      return callback
    }
  }

  func close() {
    lock.withLock {
      closed = true
      events.append("close")
    }
  }

  func setCallback(_ value: URLComponents?) { lock.withLock { callback = value } }
}

/// The browser, for the sign-in tests: it records the URL, and has the fake listener
/// answer with the request's `state` and the query `extra` adds.
func fakeBrowser(
  _ listener: McpOAuthFakeListener, extra: @escaping @Sendable (URLComponents) -> [URLQueryItem]
) -> @Sendable (URL) async -> Bool {
  { url in
    let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    var answer = URLComponents(string: "/callback")!
    let state = asked.queryItems?.first { $0.name == "state" }?.value
    answer.queryItems = [URLQueryItem(name: "state", value: state)] + extra(asked)
    listener.setCallback(answer)
    return true
  }
}

/// Keeps token sets in memory, and can refuse writes as a locked Keychain does.
final class McpOAuthMemoryKeeper: McpOAuthTokenKeeping, @unchecked Sendable {
  private let lock = NSLock()
  private var sets: [McpServerKey: McpOAuthTokenSet] = [:]
  private var locked = false
  private(set) var writes = 0

  func setLocked(_ value: Bool) { lock.withLock { locked = value } }

  func load(_ key: McpServerKey) throws -> McpOAuthTokenSet? { lock.withLock { sets[key] } }

  func save(_ set: McpOAuthTokenSet, for key: McpServerKey) throws {
    try lock.withLock {
      guard !locked else { throw McpOAuthFailure.keychain }
      writes += 1
      sets[key] = set
    }
  }

  func delete(_ key: McpServerKey) throws { _ = lock.withLock { sets.removeValue(forKey: key) } }

  func keys() throws -> [McpServerKey] { lock.withLock { Array(sets.keys) } }
}

/// Metadata JSON for a fake authorization server at `issuer`.
func fakeServerMetadata(
  issuer: String, registration: Bool = true, revocation: Bool = true,
  scopes: [String]? = nil, methods: [String] = ["S256"], sendsIss: Bool = false
) -> String {
  var fields = [
    "\"issuer\":\"\(issuer)\"",
    "\"authorization_endpoint\":\"\(issuer)/authorize\"",
    "\"token_endpoint\":\"\(issuer)/token\"",
    "\"code_challenge_methods_supported\":[\(methods.map { "\"\($0)\"" }.joined(separator: ","))]",
  ]
  if registration { fields.append("\"registration_endpoint\":\"\(issuer)/register\"") }
  if revocation { fields.append("\"revocation_endpoint\":\"\(issuer)/revoke\"") }
  if let scopes {
    fields.append("\"scopes_supported\":[\(scopes.map { "\"\($0)\"" }.joined(separator: ","))]")
  }
  if sendsIss { fields.append("\"authorization_response_iss_parameter_supported\":true") }
  return "{" + fields.joined(separator: ",") + "}"
}
