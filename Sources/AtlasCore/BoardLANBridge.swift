import Darwin
import Foundation
import Network
import Security
import SystemConfiguration

public enum BoardLANAddress {
  public struct Candidate: Hashable, Sendable {
    public let host, interface, label: String
    fileprivate let rank: Int
  }

  static func candidate(host: String, interface: String, flags: UInt32, displayName: String? = nil) -> Candidate? {
    var address = in_addr()
    guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_LOOPBACK) == 0,
          inet_pton(AF_INET, host, &address) == 1 else { return nil }
    let bits = UInt32(bigEndian: address.s_addr)
    let a = bits >> 24, b = (bits >> 16) & 255
    guard a != 0, a != 127, a < 224, !(a == 169 && b == 254) else { return nil }
    let local = a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
    let vpn = a == 100 && (64...127).contains(b)
    let name = vpn && interface.hasPrefix("utun") ? CoreL10n.LAN.tailscale : displayName ?? interface
    return Candidate(host: host, interface: interface, label: "\(name) · \(host)", rank: local ? 0 : vpn ? 1 : 2)
  }

  static func ranked(_ addresses: [Candidate]) -> [Candidate] {
    addresses.sorted { ($0.rank, $0.interface.hasPrefix("en") ? 0 : 1, $0.interface, $0.host)
      < ($1.rank, $1.interface.hasPrefix("en") ? 0 : 1, $1.interface, $1.host) }
  }

  public static func discover() -> [Candidate] {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { return [] }
    defer { freeifaddrs(first) }
    var names: [String: String] = [:]
    for interface in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
      if let key = SCNetworkInterfaceGetBSDName(interface) as String? {
        names[key] = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
      }
    }
    var found: [Candidate] = []
    for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
      let item = ptr.pointee
      guard let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET else { continue }
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count),
                        nil, 0, NI_NUMERICHOST) == 0 else { continue }
      let key = String(cString: item.ifa_name)
      if let value = candidate(host: String(cString: buffer), interface: key, flags: item.ifa_flags, displayName: names[key]) {
        found.append(value)
      }
    }
    return ranked(found)
  }
}

public struct QuickNoteInput: Sendable, Decodable {
  public let title, body, tag: String
  static let tags = BoardTag.statuses.filter { ["待定", "风险", "已定稿"].contains($0.name) }

  static func decodeJSON(_ data: Data) -> Self? {
    guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else { return nil }
    // Foundation accepts trailing commas even with JSON5 disabled. Check punctuation
    // outside quoted strings before letting Codable validate the structure and types.
    var quoted = false, escaped = false, afterComma = false
    for byte in data {
      if quoted {
        if escaped { escaped = false }
        else if byte == 0x5c { escaped = true }
        else if byte == 0x22 { quoted = false }
      } else {
        switch byte {
        case 9, 10, 13, 32: continue
        default: break
        }
        if afterComma && (byte == 0x5d || byte == 0x7d) { return nil }
        quoted = byte == 0x22
        afterComma = byte == 0x2c
      }
    }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  private enum CodingKeys: CodingKey { case title, body, tag }
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    func text(_ key: CodingKeys) throws -> String {
      try fields.decodeIfPresent(String.self, forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    title = String(try text(.title).prefix(200))
    body = String(try text(.body).prefix(8000))
    tag = try text(.tag)
    guard !(title.isEmpty && body.isEmpty), tag.isEmpty || Self.tags.contains(where: { $0.name == tag })
    else { throw LANResponse.badRequest }
  }
}

// One request per connection. Framing and authentication finish before provider code can run.
struct LANRequest {
  let path: String
  let body: Data
  static let headerLimit = 16 * 1024, bodyLimit = 64 * 1024
  private static let separator = Data("\r\n\r\n".utf8)

  static func parse(_ data: Data, token: String) throws -> Self? {
    guard let end = data.range(of: separator) else {
      if data.count >= headerLimit { throw LANResponse.tooLarge }
      return nil
    }
    guard end.upperBound <= headerLimit else { throw LANResponse.tooLarge }
    guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw LANResponse.badRequest }
    let lines = head.components(separatedBy: "\r\n")
    let request = lines[0].split(separator: " ")
    guard request.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(request[2]),
          request[1].hasPrefix("/"), let url = URLComponents(string: String(request[1])),
          url.host == nil, url.fragment == nil else { throw LANResponse.badRequest }
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { throw LANResponse.badRequest }
      let key = line[..<colon].lowercased()
      guard !key.isEmpty, key.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
            headers[key] == nil else { throw LANResponse.badRequest }
      headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    let path = url.percentEncodedPath
    let query = url.queryItems?.filter { $0.name == "token" } ?? []
    let credential = path == "/" ? (query.count == 1 ? query[0].value : nil) : headers["x-atlas-token"]
    guard !token.isEmpty, credential == token else { throw LANResponse.forbidden }
    guard (request[0] == "GET" && ["/", "/api/snapshot"].contains(path))
            || (request[0] == "POST" && path == "/api/quick-note") else { throw LANResponse.notFound }
    let length = headers["content-length"] ?? "0"
    guard headers["transfer-encoding"] == nil, !length.isEmpty, length.utf8.allSatisfy({ (48...57).contains($0) })
    else { throw LANResponse.badRequest }
    guard let size = Int(length), size <= bodyLimit else { throw LANResponse.tooLarge }
    let available = data.count - end.upperBound
    guard available <= bodyLimit else { throw LANResponse.tooLarge }
    guard available <= size, request[0] == "POST" || size == 0 else { throw LANResponse.badRequest }
    guard available == size else { return nil }
    return Self(path: path, body: Data(data[end.upperBound...]))
  }
}

struct LANResponse: Error {
  let status: String
  var type = "application/json; charset=utf-8"
  var body = Data()
  static let badRequest = Self(status: "400 Bad Request")
  static let forbidden = Self(status: "403 Forbidden")
  static let notFound = Self(status: "404 Not Found")
  static let tooLarge = Self(status: "413 Payload Too Large")

  var bytes: Data {
    let headers = [
      "HTTP/1.1 " + status, "Content-Type: " + type, "Content-Length: \(body.count)",
      "X-Content-Type-Options: nosniff", "Cache-Control: no-store", "Referrer-Policy: no-referrer",
      "X-Frame-Options: DENY", "Connection: close", "", ""
    ]
    return Data(headers.joined(separator: "\r\n").utf8) + body
  }
}

public final class BoardLANBridge: @unchecked Sendable {
  public struct RunningInfo: Sendable {
    public let port: UInt16
    public let token: String
    public let addresses: [BoardLANAddress.Candidate]
    public func url(for address: BoardLANAddress.Candidate) -> String {
      "http://\(address.host):\(port)/?token=\(token)"
    }
  }
  typealias Continuation = CheckedContinuation<RunningInfo, Error>
  private let onFailure: @Sendable (Error) -> Void
  private let bindHost: String?
  private let title: String
  private let htmlProvider: @Sendable () async throws -> String
  private let onQuickNote: @Sendable (QuickNoteInput) async throws -> String

  // Listener, clients, tasks and the start continuation belong exclusively to this queue.
  private let queue = DispatchQueue(label: "local.livingatlas.phone")
  private let queueKey = DispatchSpecificKey<Bool>()
  private var listener: NWListener?
  private var starting: Continuation?
  private final class Client: @unchecked Sendable {
    let connection: NWConnection
    var buffer = Data()
    var task: Task<Void, Never>?
    init(_ connection: NWConnection) { self.connection = connection }
  }
  private var clients: [ObjectIdentifier: Client] = [:]

  public init(bindHost: String? = nil, title: String = CoreL10n.LAN.preview,
              onFailure: @escaping @Sendable (Error) -> Void = { _ in },
              htmlProvider: @escaping @Sendable () async throws -> String,
              onQuickNote: @escaping @Sendable (QuickNoteInput) async throws -> String) {
    self.bindHost = bindHost
    self.onFailure = onFailure
    self.title = title
    self.htmlProvider = htmlProvider
    self.onQuickNote = onQuickNote
    queue.setSpecific(key: queueKey, value: true)
  }

  public func start(port: UInt16 = 0) async throws -> RunningInfo {
    try await withCheckedThrowingContinuation { continuation in
      queue.sync {
        do {
          try Task.checkCancellation()
          guard listener == nil else { throw AtlasStoreError.invalid(CoreL10n.LAN.running) }
          var bytes = [UInt8](repeating: 0, count: 24)
          guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AtlasStoreError.invalid(CoreL10n.LAN.startFailed)
          }
          let token = bytes.map { String(format: "%02x", $0) }.joined()
          let params = NWParameters.tcp
          (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
          let requested = NWEndpoint.Port(rawValue: port) ?? .any
          let addresses: [BoardLANAddress.Candidate]
          if let bindHost {
            guard let ip = IPv4Address(bindHost) else { throw AtlasStoreError.invalid(CoreL10n.LAN.noAddress) }
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: requested)
            addresses = [.init(host: bindHost, interface: bindHost, label: bindHost, rank: 0)]
          } else {
            addresses = BoardLANAddress.discover()
            guard !addresses.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.LAN.noAddress) }
          }
          let server = try NWListener(using: params, on: bindHost == nil ? requested : .any)
          listener = server
          starting = continuation
          server.stateUpdateHandler = { [weak self, weak server] state in
            guard let self, let server, self.listener === server else { return }
            switch state {
            case .ready:
              guard let port = server.port else { self.shutdown(AtlasStoreError.invalid(CoreL10n.LAN.startFailed)); return }
              self.starting?.resume(returning: RunningInfo(port: port.rawValue, token: token, addresses: addresses))
              self.starting = nil
            case .failed(let error), .waiting(let error):
              let wasRunning = self.starting == nil
              self.shutdown(error)
              if wasRunning { self.onFailure(error) }
            case .cancelled: self.shutdown(CancellationError())
            default: break
            }
          }
          server.newConnectionHandler = { [weak self, weak server] connection in
            guard let self, let server, self.listener === server, self.clients.count < 24 else { connection.cancel(); return }
            self.accept(connection, token: token)
          }
          server.start(queue: queue)
        } catch { continuation.resume(throwing: error) }
      }
    }
  }

  public func stop() {
    if DispatchQueue.getSpecific(key: queueKey) == true { shutdown(CancellationError()) }
    else { queue.sync { shutdown(CancellationError()) } }
  }

  deinit { stop() }

  private func shutdown(_ error: Error) {
    listener?.cancel()
    listener = nil
    starting?.resume(throwing: error)
    starting = nil
    for client in clients.values {
      client.task?.cancel()
      client.connection.cancel()
    }
    clients.removeAll()
  }

  private func accept(_ connection: NWConnection, token: String) {
    let client = Client(connection)
    clients[ObjectIdentifier(client)] = client
    connection.stateUpdateHandler = { [weak self, weak client] state in
      guard let client else { return }
      switch state {
      case .failed, .cancelled: self?.close(client)
      default: break
      }
    }
    connection.start(queue: queue)
    queue.asyncAfter(deadline: .now() + 30) { [weak self, weak client] in
      if let client, client.task == nil { self?.close(client) }
    }
    receive(client, token: token)
  }

  private func close(_ client: Client) {
    clients.removeValue(forKey: ObjectIdentifier(client))
    client.task?.cancel()
    client.connection.cancel()
  }

  private func receive(_ client: Client, token: String) {
    client.connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self, weak client] data, _, eof, error in
      guard let self, let client else { return }
      if let data { client.buffer.append(data) }
      do {
        if let request = try LANRequest.parse(client.buffer, token: token) {
          let html = self.htmlProvider, capture = self.onQuickNote, title = self.title, queue = self.queue
          client.task = Task { [weak self, weak client] in
            let result = await Self.respond(request, token: token, title: title, htmlProvider: html, onQuickNote: capture)
            guard !Task.isCancelled else { return }
            queue.async { [weak self, weak client] in
              if let client { self?.send(result, to: client) }
            }
          }
        } else if eof || error != nil { self.send(.badRequest, to: client) }
        else { self.receive(client, token: token) }
      } catch { self.send(error as? LANResponse ?? .badRequest, to: client) }
    }
  }

  private func send(_ reply: LANResponse, to client: Client) {
    client.connection.send(content: reply.bytes, completion: .contentProcessed { [weak self, weak client] _ in
      if let client { self?.close(client) }
    })
  }

  static func respond(_ request: LANRequest, token: String, title: String,
                      htmlProvider: @Sendable () async throws -> String,
                      onQuickNote: @Sendable (QuickNoteInput) async throws -> String) async -> LANResponse {
    do {
      try Task.checkCancellation()
      switch request.path {
      case "/":
        let page = renderMobilePage(htmlBoard: try await htmlProvider(), token: token, title: title)
        return .init(status: "200 OK", type: "text/html; charset=utf-8", body: Data(page.utf8))
      case "/api/snapshot":
        return .init(status: "200 OK", body: try JSONEncoder().encode(["html": try await htmlProvider()]))
      case "/api/quick-note":
        guard let input = QuickNoteInput.decodeJSON(request.body) else { return .badRequest }
        let id = try await onQuickNote(input)
        return .init(status: "201 Created", body: try JSONSerialization.data(withJSONObject: ["ok": true, "cardId": id]))
      default: return .notFound
      }
    } catch { return .init(status: "500 Internal Server Error") }
  }
}
