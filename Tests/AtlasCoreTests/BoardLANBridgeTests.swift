import Darwin
import Foundation
import Testing
@testable import AtlasCore

struct BoardLANBridgeTests {
  private let token = "session-key"
  private actor Notes {
    var values: [QuickNoteInput] = []
    func add(_ note: QuickNoteInput) -> String {
      values.append(note)
      return "card-\(values.count)"
    }
  }

  private func wire(_ line: String, headers: [String] = [], body: Data = Data()) -> Data {
    let head = ([line + " HTTP/1.1"] + headers + ["Content-Length: \(body.count)", "", ""]).joined(separator: "\r\n")
    return Data(head.utf8) + body
  }

  private func response(_ data: Data, notes: Notes = Notes()) async throws -> LANResponse {
    do {
      let request = try #require(try LANRequest.parse(data, token: token))
      return await BoardLANBridge.respond(request, token: token, title: "Board", htmlProvider: { "<h1>Map</h1>" },
                                          onQuickNote: { await notes.add($0) })
    } catch let response as LANResponse { return response }
  }

  @Test func authenticatesEachRouteBeforeRenderingOrWriting() async throws {
    let notes = Notes()
    for target in ["GET /", "GET /?token=wrong", "GET /api/snapshot", "GET /api/snapshot?token=session-key",
                   "POST /api/quick-note", "POST /api/quick-note?token=session-key"] {
      for headers in [[], ["X-Atlas-Token: wrong"]] {
        #expect(try await response(wire(target, headers: headers), notes: notes).status == "403 Forbidden")
      }
    }
    #expect(try await response(wire("GET /", headers: ["X-Atlas-Token: " + token])).status == "403 Forbidden")
    #expect(await notes.values.isEmpty)
    let root = try await response(wire("GET /?token=" + token))
    #expect(root.status == "200 OK")
    let page = String(decoding: root.body, as: UTF8.self)
    #expect(page.contains("sandbox=\"allow-scripts\""))
    #expect(page.contains("&lt;h1&gt;Map&lt;/h1&gt;"))
    #expect(page.contains("/api/quick-note"))
    for header in ["X-Content-Type-Options: nosniff", "Cache-Control: no-store", "Referrer-Policy: no-referrer"] {
      #expect(String(decoding: root.bytes, as: UTF8.self).contains(header))
    }
    let snapshot = try await response(wire("GET /api/snapshot", headers: ["x-ATLAS-token: " + token]))
    #expect(snapshot.status == "200 OK")
    #expect(try JSONDecoder().decode([String: String].self, from: snapshot.body)["html"] == "<h1>Map</h1>")
  }

  @Test func quickNoteValidatesUTF8JSONAndCapsWholeCharacters() async throws {
    let notes = Notes()
    func post(_ body: Data) async throws -> LANResponse {
      try await response(wire("POST /api/quick-note", headers: ["X-Atlas-Token: " + token], body: body), notes: notes)
    }
    for bad in [Data(), Data("{".utf8), Data(#"{"title":"a",}"#.utf8), Data(#"{"body":"   "}"#.utf8), Data(#"{"title":3}"#.utf8),
                Data(#"{"title":"a","tag":"other"}"#.utf8), Data([0xff]),
                try #require(#"{"title":"a"}"#.data(using: .utf16LittleEndian))] {
      #expect(try await post(bad).status == "400 Bad Request")
    }
    #expect(try await post(Data(repeating: 65, count: 65537)).status == "413 Payload Too Large")
    #expect(await notes.values.isEmpty)
    let character = "👩🏽‍🔬"
    let body = String(repeating: "潮", count: 8010)
    let json = try JSONEncoder().encode(["title": String(repeating: character, count: 201), "body": body, "tag": "风险"])
    let created = try await post(json)
    #expect(created.status == "201 Created")
    let object = try #require(try JSONSerialization.jsonObject(with: created.body) as? [String: Any])
    #expect(object["ok"] as? Bool == true)
    #expect(object["cardId"] as? String == "card-1")
    let input = try #require(await notes.values.first)
    #expect(input.title == String(repeating: character, count: 200))
    #expect(input.body == String(body.prefix(8000)))
    #expect(input.tag == "风险")
    let punctuation = Data(#"{"body":"body only, with ,} and an escaped \"quote\""}"#.utf8)
    let limit = punctuation + Data(repeating: 32, count: LANRequest.bodyLimit - punctuation.count)
    #expect(try await post(limit).status == "201 Created")
  }

  @Test func handlesFragmentsAndRejectsAmbiguousOrOversizedFraming() async throws {
    let data = wire("POST /api/quick-note", headers: ["X-Atlas-Token: " + token], body: Data(#"{"title":"a"}"#.utf8))
    for end in 0..<data.count { #expect(try LANRequest.parse(Data(data.prefix(end)), token: token) == nil) }
    let prefix = "POST /api/quick-note HTTP/1.1\r\nX-Atlas-Token: " + token + "\r\n"
    for header in ["Content-Length: -1", "Transfer-Encoding: chunked", "Content-Length: 1\r\nContent-Length: 2"] {
      #expect(try await response(Data((prefix + header + "\r\n\r\n").utf8)).status == "400 Bad Request")
    }
    #expect(try await response(Data((prefix + "Content-Length: 65537\r\n\r\n").utf8)).status == "413 Payload Too Large")
    let field = prefix + "X-Pad: "
    let pad = String(repeating: "a", count: LANRequest.headerLimit - field.utf8.count - 4)
    #expect(try LANRequest.parse(Data((field + pad + "\r\n\r\n").utf8), token: token) != nil)
    #expect(try await response(Data((field + pad + "a\r\n\r\n").utf8)).status == "413 Payload Too Large")
    #expect(try await response(Data(repeating: 65, count: LANRequest.headerLimit)).status == "413 Payload Too Large")
  }

  @Test func ranksActiveIPv4Interfaces() throws {
    func candidate(_ host: String, _ interface: String = "en0", _ flags: Int32 = IFF_UP) -> BoardLANAddress.Candidate? {
      BoardLANAddress.candidate(host: host, interface: interface, flags: UInt32(flags))
    }
    for ip in ["127.0.0.1", "169.254.3.5", "::1", "invalid", "224.0.0.1"] { #expect(candidate(ip) == nil) }
    #expect(candidate("192.168.1.1", "en1", 0) == nil)
    #expect(candidate("10.0.0.4", "lo0", IFF_UP | IFF_LOOPBACK) == nil)
    let addresses = [candidate("100.127.1.1", "utun4"), candidate("192.168.1.9"), candidate("100.64.0.1", "utun2"),
                     candidate("172.31.0.1"), candidate("100.128.0.1")].compactMap { $0 }
    let ranked = BoardLANAddress.ranked(addresses)
    #expect(ranked.map(\.host) == ["172.31.0.1", "192.168.1.9", "100.64.0.1", "100.127.1.1", "100.128.0.1"])
    #expect(ranked[2].label.contains("Tailscale"))
  }

  @Test func captureWritesOnlyToTheSharedCanvasAndIncludesReview() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let input = try JSONDecoder().decode(QuickNoteInput.self, from: Data(#"{"body":"Check date","tag":"风险"}"#.utf8))
    let id = try store.createCanvasView(title: "Review").id
    let board = store.canvas(id)
    let card = try board.capturePhoneNote(input, at: .zero)
    #expect(card.board?.tags.first?.name == "风险")
    let mark = try #require(try board.boardReviewMarks(viewID: id).first)
    #expect(mark.kind == .risk && mark.targetID == card.id && mark.targetTitle == "Check date")
    #expect(try store.boardReviewMarks(viewID: store.canvasID).isEmpty)
    #expect(try store.atlasMap().entries.isEmpty)
    #expect(try board.replayMapEdit(redo: false))
    #expect(try board.atlasMap().entries.isEmpty)
    #expect(try board.boardReviewMarks(viewID: id).isEmpty)
    #expect(try board.replayMapEdit(redo: true))
    #expect(try board.boardReviewMarks(viewID: id).first?.id == mark.id)
  }

  // Probe the OS permission itself. Other listener, HTTP, and callback failures must fail the test.
  private static var loopbackPermitted: Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return errno != EPERM && errno != EACCES }
    defer { Darwin.close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    return withUnsafePointer(to: &address) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 || (errno != EPERM && errno != EACCES)
      }
    }
  }

  @Test(.enabled(if: Self.loopbackPermitted, "Sandbox prohibits loopback sockets"))
  func liveLoopbackAndFreshTokenOnRestart() async throws {
    let notes = Notes()
    let bridge = BoardLANBridge(bindHost: "127.0.0.1", htmlProvider: { "<p>Live</p>" },
                                onQuickNote: { await notes.add($0) })
    defer { bridge.stop() }
    let running = try await bridge.start()
    #expect(running.token.range(of: "^[0-9a-f]{48}$", options: .regularExpression) != nil)
    let address = try #require(running.addresses.first)
    #expect(address.host == "127.0.0.1")
    let url = try #require(URL(string: running.url(for: address)))
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (page, get) = try await session.data(from: url)
    #expect((get as? HTTPURLResponse)?.statusCode == 200)
    #expect(String(decoding: page, as: UTF8.self).contains("&lt;p&gt;Live"))
    var post = URLRequest(url: try #require(URL(string: "/api/quick-note", relativeTo: url)?.absoluteURL))
    post.httpMethod = "POST"
    post.httpBody = Data(#"{"title":"From phone"}"#.utf8)
    post.setValue(running.token, forHTTPHeaderField: "X-Atlas-Token")
    let (_, created) = try await session.data(for: post)
    #expect((created as? HTTPURLResponse)?.statusCode == 201)
    #expect(await notes.values.count == 1)
    bridge.stop()
    bridge.stop()
    let next = try await bridge.start()
    #expect(next.token != running.token)
    post.url = URL(string: "http://127.0.0.1:\(next.port)/api/quick-note")
    let (_, denied) = try await session.data(for: post)
    #expect((denied as? HTTPURLResponse)?.statusCode == 403)
    #expect(await notes.values.count == 1)
  }
}
