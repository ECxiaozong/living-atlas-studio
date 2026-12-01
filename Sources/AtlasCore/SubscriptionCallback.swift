import Foundation
import Network

/// The browser returns to an ephemeral IPv4 loopback port belonging only to this authorization attempt.
final class SubscriptionCallback: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "LivingAtlas.ChatGPT.Callback")
  private var redirect: URL?
  private let events: AsyncThrowingStream<URL, Error>
  private let sink: AsyncThrowingStream<URL, Error>.Continuation
  private var connections = [ObjectIdentifier: NWConnection]()
  private var stopped = false
  private var expected: String?

  init() throws {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: params)
    (events, sink) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(2))
  }

  func start() async throws -> URL {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        queue.async { [self] in
          guard !self.stopped else {
            continuation.resume(throwing: CancellationError())
            return
          }
          var answered = false
          self.listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
              if !answered, let port = self.listener.port {
                let url = URL(string: "http://127.0.0.1:\(port.rawValue)/callback")!
                self.redirect = url
                answered = true
                continuation.resume(returning: url)
              }
            case .failed, .cancelled:
              let error = PlanError(CoreL10n.OAuth.listener)
              if !answered {
                answered = true
                continuation.resume(throwing: error)
              }
              self.sink.finish(throwing: error)
            default: break
            }
          }
          self.listener.newConnectionHandler = { [weak self] connection in self?.accept(connection)
          }
          self.listener.start(queue: self.queue)
          self.queue.asyncAfter(deadline: .now() + 300) { [weak self] in self?.stop() }
        }
      }
    } onCancel: {
      self.stop()
    }
  }

  func expect(_ state: String) { queue.sync { expected = state } }

  func callback(expectedState: String) async throws -> URL {
    return try await withTaskCancellationHandler {
      for try await url in events {
        if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
          .first(where: { $0.name == "state" })?.value == expectedState
        {
          return url
        }
      }
      throw PlanError(CoreL10n.OAuth.callback)
    } onCancel: {
      self.stop()
    }
  }

  func stop() {
    queue.async {
      guard !self.stopped else { return }
      self.stopped = true
      self.listener.cancel()
      for connection in self.connections.values { connection.cancel() }
      self.connections.removeAll()
      self.sink.finish(throwing: CancellationError())
    }
  }

  private func accept(_ connection: NWConnection) {
    guard connections.count < 8, !stopped else {
      connection.cancel()
      return
    }
    let id = ObjectIdentifier(connection)
    connections[id] = connection
    connection.stateUpdateHandler = { [weak self] state in
      switch state {
      case .failed, .cancelled: self?.connections.removeValue(forKey: id)
      default: break
      }
    }
    connection.start(queue: queue)
    queue.asyncAfter(deadline: .now() + 5) { [weak connection] in connection?.cancel() }
    receive(connection, accumulated: Data())
  }

  private func receive(_ connection: NWConnection, accumulated: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] data, _, done, error in
      guard let self, error == nil, let data, !data.isEmpty, let redirect else {
        connection.cancel()
        return
      }
      let input = accumulated + data
      guard input.count <= 16384 else {
        connection.cancel()
        return
      }
      let header = String(decoding: input, as: UTF8.self)
      guard header.contains("\r\n\r\n") else {
        if done { connection.cancel() } else { receive(connection, accumulated: input) }
        return
      }
      let lines = header.components(separatedBy: "\r\n")
      let parts = lines[0].split(separator: " ")
      var url: URL?
      if parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/callback?"),
        lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(redirect.port!)" }),
        let target = URL(string: "http://127.0.0.1:\(redirect.port!)" + String(parts[1])),
        let state = URLComponents(url: target, resolvingAgainstBaseURL: false)?.queryItems?.first(
          where: { $0.name == "state" })?.value,
        state == expected
      {
        url = target
      }
      let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
      let success = items.contains { $0.name == "code" && $0.value?.isEmpty == false }
        && !items.contains { $0.name == "error" }
      let title = success ? CoreL10n.OAuth.callbackReceived : CoreL10n.OAuth.callbackInvalid
      let body = """
        <!doctype html><html lang="\(CoreL10n.language)"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <title>Living Atlas</title><style>body{margin:12vh auto;padding:2rem;max-width:34rem;color:#21394b;background:#f5eedf;font:16px system-ui}main{padding:2rem;border:1px solid #b59a6b;border-radius:12px}h1{font:24px Georgia,serif}</style>
        <main><small>Living Atlas</small><h1>\(title)</h1><p>\(CoreL10n.OAuth.callbackReturn)</p></main></html>
        """
      let status = url != nil ? "200 OK" : "400 Bad Request"
      let reply =
        "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        + body
      connection.send(
        content: Data(reply.utf8),
        completion: .contentProcessed { _ in
          if let url { self.sink.yield(url) }
          connection.cancel()
        })
    }
  }
}
