import Foundation
import Network

/// The loopback callback (RFC 8252 §7.3): a listener on `127.0.0.1` that waits for the
/// browser's redirect.
package protocol McpOAuthCallbackListening: Sendable {
  /// Opens on `port` (0 for any free one) and returns the port it got; throws
  /// `noCallbackPort` when it can't. `accepts` says which request ends the wait.
  func open(port: UInt16, accepts: @escaping @Sendable (URLComponents) -> Bool) async throws
    -> UInt16
  /// The first request `accepts` took; the listener closes then, or with `timedOut` after
  /// `timeout` seconds.
  func wait(timeout: TimeInterval) async throws -> URLComponents
  /// Closes the listener; a `wait` still going ends with `timedOut`.
  func close()
}

/// The real listener, on Network.framework. Each request gets a fixed page, and its
/// query string is never logged.
package final class McpOAuthLoopbackListener: McpOAuthCallbackListening, @unchecked Sendable {
  // Everything below is guarded by `lock`.
  private let lock = NSLock()
  private let queue = DispatchQueue(label: "au.fjcp.fx-macroscope.mcp-oauth.loopback", qos: .utility)
  private var listener: NWListener?
  private var accepts: (@Sendable (URLComponents) -> Bool)?
  private var result: Result<URLComponents, Error>?
  private var waiter: CheckedContinuation<URLComponents, Error>?

  package init() {}

  package func open(port: UInt16, accepts: @escaping @Sendable (URLComponents) -> Bool)
    async throws -> UInt16
  {
    let parameters = NWParameters.tcp
    parameters.allowLocalEndpointReuse = false
    parameters.requiredLocalEndpoint = .hostPort(
      host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
    let listener: NWListener
    do { listener = try NWListener(using: parameters) } catch {
      throw McpOAuthFailure.noCallbackPort
    }
    // A listener from an earlier open (one that failed, say) is cancelled first.
    let previous: NWListener? = lock.withLock {
      let previous = self.listener
      self.listener = listener
      self.accepts = accepts
      self.result = nil
      return previous
    }
    previous?.cancel()
    listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
    let ready: UInt16
    do { ready = try await started(listener) } catch {
      dropListener(listener)
      throw error
    }
    guard ready != 0 else {
      close()
      throw McpOAuthFailure.noCallbackPort
    }
    return ready
  }

  /// Starts the listener; its port once ready, or `noCallbackPort` when it fails.
  private func started(_ listener: NWListener) async throws -> UInt16 {
    try await withCheckedThrowingContinuation { continuation in
      let once = Once()
      listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if once.claim() { continuation.resume(returning: listener.port?.rawValue ?? 0) }
        case .failed, .cancelled:
          if once.claim() { continuation.resume(throwing: McpOAuthFailure.noCallbackPort) }
        default: break
        }
      }
      listener.start(queue: queue)
    }
  }

  /// Cancels a listener that never got ready, and forgets it if it is still the current one.
  private func dropListener(_ listener: NWListener) {
    lock.withLock {
      if self.listener === listener {
        self.listener = nil
        accepts = nil
      }
    }
    listener.cancel()
  }

  package func wait(timeout: TimeInterval) async throws -> URLComponents {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let done: Result<URLComponents, Error>? = lock.withLock {
          if let result { return result }
          waiter = continuation
          return nil
        }
        if let done {
          continuation.resume(with: done)
          return
        }
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
          self?.finish(.failure(McpOAuthFailure.timedOut))
        }
      }
    } onCancel: {
      finish(.failure(CancellationError()))
    }
  }

  package func close() { finish(.failure(McpOAuthFailure.timedOut)) }

  private func finish(_ outcome: Result<URLComponents, Error>) {
    let (final, waiting, listener) = lock.withLock {
      let final = result ?? outcome
      result = final
      let taken = (final, waiter, self.listener)
      waiter = nil
      self.listener = nil
      accepts = nil
      return taken
    }
    listener?.cancel()
    waiting?.resume(with: final)
  }

  private func serve(_ connection: NWConnection) {
    connection.start(queue: queue)
    receive(connection, Data())
  }

  private func receive(_ connection: NWConnection, _ sofar: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] data, _, isComplete, error in
      guard let self else { return connection.cancel() }
      var buffer = sofar
      if let data { buffer.append(data) }
      let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
      if headerEnd == nil, !isComplete, error == nil, buffer.count < 16384 {
        return self.receive(connection, buffer)
      }
      self.answer(connection, McpOAuthLoopback.requestTarget(buffer))
    }
  }

  private func answer(_ connection: NWConnection, _ target: URLComponents?) {
    let accepts = lock.withLock { self.accepts }
    let page: McpOAuthLoopback.Page
    if let target, target.path == "/callback" {
      if let accepts, accepts(target) {
        page = .done
        finish(.success(target))
      } else {
        page = .unexpected
      }
    } else {
      page = .notFound
    }
    connection.send(
      content: page.response, isComplete: true,
      completion: .contentProcessed { _ in connection.cancel() })
  }

  /// Lets one of several callbacks resume a continuation.
  private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
      lock.withLock {
        if claimed { return false }
        claimed = true
        return true
      }
    }
  }
}

/// The pure parts of the loopback callback, tested inside the sandbox.
package enum McpOAuthLoopback {
  /// The target of an HTTP request's first line, if it is a `GET`.
  package static func requestTarget(_ request: Data) -> URLComponents? {
    guard let end = request.range(of: Data("\r\n".utf8)),
      let line = String(data: request[request.startIndex..<end.lowerBound], encoding: .utf8)
    else { return nil }
    let parts = line.split(separator: " ")
    guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1.") else { return nil }
    return URLComponents(string: String(parts[1]))
  }

  /// The fixed pages the listener answers with.
  package enum Page {
    case done, unexpected, notFound

    var status: String {
      switch self {
      case .done: "200 OK"
      case .unexpected: "400 Bad Request"
      case .notFound: "404 Not Found"
      }
    }

    package var text: String {
      switch self {
      // Served before the code and `iss` are checked, so it never says the sign-in worked.
      case .done:
        "FXMacroscope has the browser's answer, and shows whether the sign-in worked."
        + " You can close this tab."
      case .unexpected: "FXMacroscope wasn't expecting this sign-in."
      case .notFound: "Not found."
      }
    }

    var response: Data {
      let body = "<!doctype html><meta charset=utf-8><title>FXMacroscope</title><p>\(text)</p>"
      let head =
        "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
        + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n"
        + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n\r\n"
      return Data((head + body).utf8)
    }
  }
}
